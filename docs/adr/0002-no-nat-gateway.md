# ADR 0002: No NAT gateway; public IP with nothing inbound but WireGuard

Status: accepted (2026-12-09)

**Context.** The instance needs outbound HTTPS for packages, SSM, CloudWatch and S3. The usual pattern is a private
subnet behind a NAT gateway.

**Options.**
- *NAT gateway*: about USD 0.045/h (about USD 33/month) plus USD 0.045/GB processed, per AZ.
- *Interface endpoints for SSM, EC2 messages, SSM messages, CloudWatch and Logs*: about USD 7/month each per AZ, and
  packages would still need a path out.
- *Public IP in a public subnet*: the instance is addressable, but the security group admits only UDP 51820 from
  known clients and the app binds to the tunnel address.

**Decision.** A public IP, plus an S3 gateway endpoint, which is free and keeps backup traffic on the AWS network.

**Consequences.** It saves about USD 30 to 60/month at this scale. The instance's public address is a target for scans,
which the flow logs show being rejected. In the three-tier project, the instances sit in private subnets and use
interface endpoints instead, because there the ALB is the only public entry point.
