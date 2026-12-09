# Lantern

[![ci](https://github.com/vzuliani97/lantern/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/vzuliani97/lantern/actions/workflows/ci.yml)

An internal service on **EC2** that the internet cannot reach: clients come in through a **WireGuard VPN**, operators
through **SSM** (no SSH, no bastion). The service is watched by **CloudWatch** agent metrics, logs, alarms and a
dashboard, and backed up to **S3** with versioning, KMS, a lifecycle policy and a TLS-only bucket policy. Everything is
**Terraform**, and one workflow run builds it, tests it, runs an outage drill and destroys it. Personal portfolio
project.

**Run it:** locally, `pytest` and `terraform -chdir=terraform init -backend=false && terraform -chdir=terraform validate`.
The full build, attack, drill and teardown is [`rehearsal.yml`](.github/workflows/rehearsal.yml), run by hand against
the sandbox account.
Latest result: [below](#latest-result-2026-12-09-run-48322922202).

**Read first:** [docs/architecture.md](docs/architecture.md) covers the requirements, the design, the decisions with
their alternatives and costs, a Well-Architected checklist, and how each requirement is tested.

## What the rehearsal proves

| Requirement | Check |
|---|---|
| Only reachable through the tunnel | HTTP 200 via the tunnel; nothing on the public IP; flow logs show the rejects |
| No SSH | port 22 closed; all configuration through SSM Run Command |
| No IMDSv1 | an IMDSv1 request from the instance returns 401 |
| Outage is noticed | app stopped → time to alarm, app started → time to OK, both measured |
| Backups restore | SSE-KMS object, checksum verified, every file identical after restore; non-KMS and plain-HTTP requests denied |
| Nothing left behind | EC2, VPC, EBS, S3, CloudWatch Logs, alarms and IAM each checked after destroy |

## Latest result (2026-12-09, [run 48322922202](https://github.com/vzuliani97/lantern/actions/runs/48322922202))

- Terraform apply 61 s, instance ready 11 s later; every check above passed.
- Outage drill: app stopped → alarm in 118 s; app started → OK in 118 s (60 s period, 2 evaluations).
- Backup: SSE-KMS object, checksum match, restored files identical.
- 137 rejected probes in the VPC flow logs.
- Destroy: 33 resources removed, 0 leftovers across EC2, VPC, EBS, S3, Logs, alarms and IAM.

Each item is in [evidence/index.json](evidence/index.json) with its limitations. The two failed runs before it, and what each one changed, are in [docs/rehearsal-log.md](docs/rehearsal-log.md).

## Layout

```
terraform/   VPC, security group, flow logs, EC2 (IMDSv2, encrypted gp3, no key), IAM, S3, CloudWatch
instance/    cloud-init, the app (Python stdlib, bound to the tunnel), backup script, CloudWatch agent config
scripts/     ssm-run.sh: run a command on the instance through SSM and return its output
.github/     ci.yml (tests, shellcheck, terraform validate, Checkov, Gitleaks); rehearsal.yml (the AWS run)
```

MIT licensed.
