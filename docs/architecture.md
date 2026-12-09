# Lantern: architecture

A small internal service on EC2 that nobody on the internet can reach, administered without SSH, observed by
CloudWatch and backed up to S3. Written the way I would hand a design to a team: requirements first, then the
decisions and what they cost, then how each claim is tested.

## Requirements

| # | Requirement | Type |
|---|---|---|
| R1 | The service is reachable only by authorized clients over an encrypted tunnel; nothing listens on the public internet except the tunnel endpoint | Security |
| R2 | No SSH keys and no bastion; every administrative action is authenticated by IAM and logged | Security, operations |
| R3 | Instance metadata credentials cannot be stolen through an SSRF (IMDSv1 off) | Security |
| R4 | Operators learn within about 2 minutes that the service process is down, and when it recovers | Operations |
| R5 | Data is backed up hourly, encrypted, versioned and restorable with a verified checksum (RPO 1 h) | Reliability |
| R6 | Steady-state cost stays within the free tier where possible; a full rehearsal costs cents | Cost |
| R7 | The whole environment is reproducible from code and can be destroyed with nothing left behind | Operations |

Out of scope, stated so nobody assumes it: high availability (one instance, one AZ), autoscaling, a database.
Those are the subject of the three-tier project.

## Design

```mermaid
flowchart LR
  subgraph Internet
    C[VPN client<br/>GitHub runner in CI]
    O[Operator<br/>AWS console / CLI]
  end
  subgraph VPC["VPC 10.40.0.0/16 (one public subnet, no NAT)"]
    subgraph SG["Security group: in UDP 51820 from client /32 only"]
      I["EC2 t3.micro, Amazon Linux 2023<br/>WireGuard wg0 10.66.0.1<br/>lantern-app bound to 10.66.0.1:8080<br/>CloudWatch agent, hourly backup timer<br/>IMDSv2 only, encrypted gp3, no key pair"]
    end
    E[(S3 gateway endpoint)]
  end
  C -- "WireGuard UDP 51820" --> I
  O -- "SSM Session Manager / Run Command (HTTPS, IAM)" --> SSM[Systems Manager]
  SSM --> I
  I -- "metrics, app logs" --> CW[CloudWatch<br/>alarms, dashboard, SNS]
  I -- "SSE-KMS backups" --> E --> S3[(S3 versioned bucket<br/>TLS-only, BPA, lifecycle)]
  VPC -. "REJECT flow logs" .-> CW
  CW -- "system check failed" --> R[EC2 auto-recover]
```

**Two layers keep the app private (R1).** The security group admits only WireGuard from known client addresses, and
the app binds to the tunnel address, so it would stay unreachable even if someone opened port 8080 in the security
group by mistake. The test suite checks both: a request to the public IP times out, a request through the tunnel
returns 200.

**Administration without SSH (R2).** No key pair exists. Systems Manager reaches the instance over its outbound HTTPS
connection, so there is no inbound admin port. Each command is authorized by IAM and logged in CloudTrail. The CI
workflow does all of its configuration this way, including adding the VPN peer.

**Observability (R4).** The CloudWatch agent sends 60-second memory, disk and process-count metrics into a `Lantern`
namespace. The instance role may write only to that namespace. The `app-down` alarm watches the process count and
treats missing data as breaching: if the agent stops reporting, nobody can vouch for the app either. A log metric filter
turns "BACKUP FAILED" lines into an alarm. VPC flow logs record rejected packets only, which shows the probes the
security group dropped at almost no volume. If AWS reports a host failure, an alarm on `StatusCheckFailed_System`
recovers the instance onto new hardware.

**Backups (R5).** A systemd timer runs every hour. Each run writes a tarball, a manifest with its SHA-256 and the file
count to `backups/<UTC time>/`. A bucket policy denies uploads that are not SSE-KMS and denies any request without TLS.
The role may write only under `backups/`. Versioning protects against overwrites, and a lifecycle rule moves objects to
Glacier Instant Retrieval after 30 days and expires them at 90. A restore is a test, not an assumption: CI downloads the
latest backup on the instance, checks the manifest checksum and compares every file.

## Decisions and alternatives

| Decision | Chosen | Alternatives considered | Why |
|---|---|---|---|
| Private access | Self-managed WireGuard on the instance | AWS Client VPN; SSM port forwarding; public ALB with auth | Client VPN costs about USD 0.10/h per subnet association plus USD 0.05/h per connection (over USD 70/month always on). WireGuard is free and small, but I operate it: keys, peers, patching. For a team I would pick Client VPN with SSO, or SSM port forwarding if only admins need access ([ADR 0001](adr/0001-wireguard-over-client-vpn.md)). |
| Outbound internet | Public IP, no inbound except WireGuard, S3 gateway endpoint | NAT gateway; interface endpoints in a private subnet | A NAT gateway is about USD 33/month before data, and SSM/CloudWatch interface endpoints are about USD 7/month each. The trade-off is a public IP on the instance, mitigated by the security group and the tunnel-bound app ([ADR 0002](adr/0002-no-nat-gateway.md)). |
| Admin access | SSM Session Manager and Run Command | Bastion host with SSH keys | No open port, no keys to rotate, and IAM plus CloudTrail for every action. |
| Encryption keys | AWS-managed key for S3 (bucket key on) | Customer-managed KMS key | A CMK costs USD 1/month and outlives a destroyed stack by at least 7 days. With a CMK I would get key policy separation and my own rotation; for real customer data I would take it. |
| Monitoring resolution | Agent metrics at 60 s, basic EC2 metrics | Detailed EC2 monitoring | Detailed monitoring is billed per metric; the agent already gives 60-second data for what the alarms use. |
| Availability | One instance with auto-recover and hourly backups | ASG of one across AZs; multi-AZ | Single-AZ is acceptable for an internal tool with RPO 1 h and an RTO of one Terraform apply (about 3 minutes plus boot). The three-tier project covers the multi-AZ pattern. |

## Cost

us-east-2 on-demand prices checked 2026-12-09; free-tier allowances are not subtracted.

| Item | If left running (USD/month) | Per 25-minute rehearsal |
|---|---|---|
| t3.micro (free-tier eligible) | 7.59 | 0.004 |
| Public IPv4 address | 3.65 | 0.002 |
| gp3 8 GiB | 0.64 | < 0.001 |
| CloudWatch: 3 custom metrics, 5 alarms, 1 dashboard (within the always-free tier) | 0 to 1.50 | < 0.01 |
| VPC flow logs (REJECT only), app logs | < 0.10 | < 0.001 |
| S3 + AWS-managed KMS | < 0.05 | < 0.001 |
| **Total** | **about 12** | **about 0.01** |

The rehearsal creates everything and destroys it in the same run, so the steady state is zero.

## Well-Architected checklist

| Pillar | How this design addresses it | Gap I would close next |
|---|---|---|
| Security | No inbound admin port, tunnel-bound app, IMDSv2, least-privilege role (own metric namespace, own S3 prefix), TLS-only and KMS-only bucket, encrypted EBS, flow logs | WireGuard keys managed by hand; for a team, Client VPN with SSO or keys in Secrets Manager with rotation |
| Reliability | Auto-recover on host failure, hourly verified backups, infrastructure as code | Single AZ; restore to a new instance is not automated yet |
| Performance | t3.micro is enough for a low-traffic internal API; burst credits are visible in CloudWatch | No load test on this one (the gateway project has k6) |
| Cost | No NAT, no interface endpoints, no CMK, free-tier instance, ephemeral rehearsals | Savings Plans only make sense for an always-on fleet |
| Operational excellence | Alarms with OK actions, a dashboard, an outage drill measured every run, one-command teardown with a leftover check | SNS goes to e-mail only if configured; no on-call routing |
| Sustainability | Smallest instance, nothing left running between rehearsals | - |

## How each requirement is tested

`.github/workflows/rehearsal.yml` builds the stack and checks each requirement against it:

| Requirement | Check in the rehearsal |
|---|---|
| R1 | `curl` through the tunnel returns 200; `curl` to the public IP on 8080 gets no answer; flow logs show REJECT records |
| R2 | Port 22 is closed; every configuration step goes through SSM Run Command |
| R3 | From the instance, an IMDSv1 request returns 401 |
| R4 | The app is stopped; the time until the alarm is ALARM is measured; the app is started; the time until OK is measured |
| R5 | A backup is run, checked for `aws:kms`, restored on the instance, checksum verified, files compared; an SSE-S3 upload and a plain-HTTP request are both denied |
| R6 | Instance type is fixed to t3.micro by variable and by the sandbox permissions boundary |
| R7 | `terraform destroy`, then EC2, VPC, EBS, S3, CloudWatch Logs, alarms and IAM are each asked for anything tagged or named `lantern`; any leftover fails the run |
