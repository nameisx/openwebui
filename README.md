---
title: Open WebUI
emoji: 💬
colorFrom: indigo
colorTo: blue
sdk: docker
app_port: 8080
pinned: false
short_description: Stock Open WebUI with private S3 persistence
---

# Open WebUI — public Space, private bucket, nothing lost on restart

Stock Open WebUI (exact same login + chat UI), running on a **public** Hugging Face Space, with everything that matters living in your **private** bucket under `openwebui/data`:

```
s3://<your-bucket>/openwebui/data/webui.db/   ← database: users, passwords, sessions, ALL chats
s3://<your-bucket>/openwebui/data/uploads/    ← file uploads (avatars, attachments)
```

How it stays robust: Space disks are wiped on every restart/rebuild, so [Litestream](https://litestream.io) runs alongside Open WebUI, streams every database change to the bucket about once per second, does a final sync on shutdown, and restores the whole database on boot before Open WebUI starts. Uploads never touch the disk long-term — Open WebUI writes them straight to the bucket via its native S3 storage. All credentials live only in **Settings → Variables and secrets**, never in this public repo.

## Files in this repo (all 3 required, at repo root)

| File | Job |
|---|---|
| `Dockerfile` | Stock `ghcr.io/open-webui/open-webui` + Litestream binary + non-root (UID 1000) permissions |
| `entrypoint.sh` | Checks secrets → restores DB from bucket → runs Open WebUI under replication |
| `README.md` | This file — the frontmatter above configures the Space (Docker SDK, port 8080) |

## Setup (once, ~5 minutes)

**1. Bucket + keys.** Create a private bucket (AWS S3, or S3-compatible like Cloudflare R2 / Backblaze B2 / MinIO). Create an access key limited to just this bucket — minimal AWS IAM policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow", "Action": ["s3:ListBucket"],
      "Resource": "arn:aws:s3:::YOUR_BUCKET" },
    { "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
      "Resource": "arn:aws:s3:::YOUR_BUCKET/openwebui/*" }
  ]
}
```

(DeleteObject is required — Litestream prunes old snapshots, and Open WebUI deletes removed uploads.)

**2. Create the Space.** New Space → SDK: **Docker** → visibility can be Public. Upload the 3 files.

**3. Add secrets** in Space **Settings → Variables and secrets** (all as *secrets*, not variables):

| Secret | Value | Why |
|---|---|---|
| `S3_ACCESS_KEY_ID` | your key id | bucket auth (used by Litestream **and** Open WebUI) |
| `S3_SECRET_ACCESS_KEY` | your secret key | bucket auth |
| `S3_BUCKET_NAME` | e.g. `my-openwebui-bucket` | target bucket |
| `S3_REGION_NAME` | e.g. `us-east-1` (R2: `auto`) | region |
| `S3_ENDPOINT_URL` | e.g. `https://s3.us-east-1.amazonaws.com` | also R2/B2/MinIO endpoints work |
| `WEBUI_SECRET_KEY` | output of `openssl rand -base64 32` | **critical** — fixed key = sessions survive restarts; without it everyone is logged out every reboot |
| `WEBUI_ADMIN_EMAIL` | your login email | admin account auto-created on first boot, credentials hidden in secrets |
| `WEBUI_ADMIN_PASSWORD` | strong password | seeds the admin account (first boot only) |
| `OPENAI_API_KEY` | your model provider key | so chat works; key stays hidden while Space is public |
| `OPENAI_API_BASE_URL` | optional, for OpenRouter/Groq/etc. | any OpenAI-compatible API |

Optional variables: `S3_FORCE_PATH_STYLE=true` (MinIO and some S3-compatibles), `BUCKET_PREFIX` (defaults to `openwebui/data`), `WEBUI_ADMIN_NAME`, `ENABLE_SIGNUP` (auto-set to `false` when admin secrets are present — the public Space shows only the login page and nobody else can register; flip to `true` if you want open sign-ups, new users still land as "pending" until you approve them).

**4.** The Space builds and starts. Log in with your admin email/password. Done.

## What happens on every kind of restart ✔

| Event | What the setup does |
|---|---|
| **Restart Space** | Final DB sync on shutdown → boot → local disk kept if present (always newest), else restored from bucket → you're still logged in |
| **Factory rebuild** (= how you **update** Open WebUI, pulls latest image) | Fresh disk → full restore from bucket → same users, same chats, new Open WebUI version |
| **Sleep → wake** (free Spaces pause when idle) | Same as restart — Litestream flushes before pause, restores/resumes on wake |
| **Crash / hardware move** | Worst case you lose ~the last second of writes; everything else restores automatically |
| **First ever boot** | Bucket empty → starts fresh, creates admin from secrets, backups begin immediately |

To **update** Open WebUI later: Space **Settings → Factory rebuild**. That's it — data comes back from the bucket. For fully reproducible builds, pin a version in the Dockerfile (`ARG OPENWEBUI_TAG=v0.6.x`) instead of `main`.

## Verify it's working (2 minutes)

1. Open **Logs → Container**: you should see `[persist]` lines (`Fresh disk detected…` / `No backup in bucket yet` on first boot) followed by Litestream `replicating to: name="s3"` and the Open WebUI banner.
2. Log in, send a test chat.
3. Check the bucket: objects appear under `openwebui/data/webui.db/generations/…`.
4. **Settings → Factory rebuild**. After it's up: logs show `Restore complete`, your login still works, the test chat is there.

If that round-trip passes, every future restart is covered.

## Point-in-time recovery (bonus)

Snapshots every 6h, 72h retention — deleted something by accident? From any machine with the same env vars:

```bash
litestream restore -timestamp 2026-07-03T15:00:00Z \
  -o webui.db "s3://YOUR_BUCKET/openwebui/data/webui.db"
```

Then upload that `webui.db` back, or just inspect it locally.

## Notes & limits

- **Run exactly one instance.** Two Spaces replicating to the same bucket path will corrupt the backup's restore chain. Duplicate the Space? Change `BUCKET_PREFIX`.
- Chats, users, hashed passwords, API-key settings and UI config all live in `webui.db` → all replicated. RAG vector indexes are rebuilt from the (S3-stored) source files if you re-add them; they're not streamed.
- Keys can be rotated anytime in Settings → secrets → Restart Space.
- Nothing secret is baked into the image or this repo — safe to keep the Space public.
