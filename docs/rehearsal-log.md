# Rehearsal log

Every AWS run of `rehearsal.yml`, what broke and what changed because of it. Blameless format: the question is what
the system allowed, not who typed what.

## 2026-12-09: three runs to the first full pass

| Run | Result | Where it stopped |
|---|---|---|
| [48320796569](https://github.com/vzuliani97/lantern/actions/runs/48320796569) | fail | VPN join, after apply, SSM and cloud-init had all passed |
| [48321732525](https://github.com/vzuliani97/lantern/actions/runs/48321732525) | fail | CloudWatch check, after every network and S3 check had passed |
| [48322922202](https://github.com/vzuliani97/lantern/actions/runs/48322922202) | **pass** | all checks; outage drill; backup/restore; destroy with 0 leftovers |

All three destroyed everything they created: the teardown runs on `always()` with fresh credentials, and the
leftover check found nothing after each.

### Run 1: the client key could not be read

**Symptom.** `wg-quick up wg0` on the runner failed with `fopen: Permission denied` in its `PostUp`, so the tunnel
never came up.

**Cause.** The workflow generated the client private key into `/tmp` as the runner user (mode 600 under `umask 077`)
and then ran `wg-quick` with `sudo`. `wg` opening that file from the world-writable, sticky `/tmp` was refused.

**Change.** The key is now generated straight into `/etc/wireguard/client.key` through `sudo tee`, in a 700 directory
owned by root, which is where WireGuard expects keys anyway. Commit `4d84c37`.

**Lesson.** Keep secrets out of shared temporary directories even on a throwaway runner; put them where the consuming
tool's own permission model expects them.

### Run 2: a correct result reported as a failure

**Symptom.** The CloudWatch check printed `app_log_health_requests: 0 2 0` and failed with `integer expected`.

**Cause.** `aws logs filter-log-events` paginates, and with `--output text` the CLI applies the `length(events)`
query to each page, so the count came back as one number per page. The logs had arrived (2 events); the check was
wrong, not the system. The same pattern was in the flow-log step.

**Change.** Both counts are summed across pages, and the log check retries for up to two minutes while ingestion
catches up. Commits `5eb44be`, `4a12578`. The run that would have used the half-fixed workflow was cancelled before
approval rather than spend a rehearsal on a known bug.

**Lesson.** When a test talks to a paginated API, count the way the API pages, and make the test fail with the raw
value in the log, as this one did, so the cause is visible in one read.

### Run 3: full pass

Apply 61 s, instance ready 11 s later. App reachable only through the tunnel; SSH closed; IMDSv1 refused (401);
uploads without SSE-KMS and plain-HTTP requests denied by the bucket policy; Block Public Access 4/4. Outage drill:
app stopped → alarm in 118 s, restarted → OK in 118 s (60 s period, 2 evaluations). Backup restored byte-identical
with a matching SHA-256. 137 rejected flows logged. 33 resources destroyed, 0 leftovers. Details in
[evidence/index.json](../evidence/index.json).

**Follow-up.** 118 s to alarm is the evaluation design (two 60-second periods plus agent and CloudWatch delay). If the
service needed faster detection, the next step is a 10-second high-resolution metric for the process count, at a
higher alarm cost.
