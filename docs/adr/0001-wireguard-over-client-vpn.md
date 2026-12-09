# ADR 0001: WireGuard on the instance instead of AWS Client VPN

Status: accepted (2026-12-09)

**Context.** The service must be reachable only through an encrypted tunnel (R1), and the project's AWS budget is
about USD 20/month.

**Options.**
- *AWS Client VPN*: managed, integrates with SSO and certificates, and scales to many users. Costs about USD 0.10/h per
  associated subnet plus USD 0.05/h per active connection, so over USD 70/month always on.
- *SSM port forwarding*: no VPN at all, IAM-authenticated, free. It suits administrators, not services or many users.
- *WireGuard on the instance*: free, fast and simple, but self-managed: key distribution, peer lifecycle and patching
  are mine.

**Decision.** WireGuard, with peers added at runtime through SSM and nothing about clients stored on disk.

**Consequences.** Cheap, and it demonstrates network-level isolation. For a team I would move to Client VPN with SSO, or
to SSM port forwarding if only admins need access. Key rotation is manual today.
