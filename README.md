---
title: Open WebUI
emoji: 💬
colorFrom: indigo
colorTo: blue
sdk: docker
app_port: 8080
pinned: false
short_description: Stock Open WebUI persisted to an HF Storage Bucket
---

# Open WebUI — public Space, private HF bucket, nothing lost on restart

Stock Open WebUI (exact same login + chat UI) on a **public** Space, with everything that matters living in your **private** Hugging Face Storage Bucket `johnwick3690/openwebui`:

```
hf://buckets/johnwick3690/openwebui/openwebui/data/webui.db    ← users, passwords, ALL chats
hf://buckets/johnwick3690/openwebui/openwebui/data/uploads/    ← file uploads
```

Note: HF Storage Buckets have **no S3 API** (it's on their roadmap, not live), so there are no S3 access keys — don't add any `S3_*` secrets, and delete them if you already did. This setup talks to the bucket the native HF way instead. Space disks are wiped on restart, so the entrypoint restores your data from the bucket on boot, takes a crash-safe SQLite snapshot + syncs it every 60 seconds while running, and does a final sync on shutdown.

## Files in this repo (all 3 at repo root)

| File | Job |
|---|---|
| `Dockerfile` | Stock Open WebUI image + the official `hf` CLI in an isolated venv |
| `entrypoint.sh` | Restore from bucket → run Open WebUI → periodic + shutdown backups |
| `README.md` | This file — the frontmatter above configures the Space (Docker, port 8080) |

## Setup

**1. Upload the 3 files** to your Docker-SDK Space (replace the old ones — same names).

**2. Remove the old `S3_*` secrets** if present (they can't work with an HF bucket).

**3. Add these secrets** in Space **Settings → Variables and secrets**:

| Secret | Value | Why |
|---|---|---|
| `HF_TOKEN` | a **Write** token from [hf.co/settings/tokens](https://huggingface.co/settings/tokens) → *Create new token* | lets the Space read/write your private bucket |
| `WEBUI_SECRET_KEY` | any long random string (40+ chars) | **critical** — fixed key = you stay logged in across restarts |
| `WEBUI_ADMIN_EMAIL` | your login email | admin auto-created on first boot, hidden in secrets |
| `WEBUI_ADMIN_PASSWORD` | strong password | seeds the admin (first boot only; sign-ups auto-lock) |
| `OPENAI_API_KEY` | your model provider key | so chat works; hidden while the Space is public |
| `OPENAI_API_BASE_URL` | optional (OpenRouter/Groq/etc.) | any OpenAI-compatible API |

That's it — the Space restarts when you save secrets, and it goes live.

**Optional upgrade — mount the bucket instead of using a token.** Spaces can mount a bucket as a read-write volume, managed by the platform. If a volume is mounted at `/bucket`, the script detects it automatically, prefers it, and `HF_TOKEN` is no longer needed for storage. From any machine with the `hf` CLI (`pip install -U "huggingface_hub[cli]"`, then `hf auth login`):

```bash
hf spaces volumes set johnwick3690/YOUR-SPACE-NAME -v hf://buckets/johnwick3690/openwebui:/bucket
```

Optional variables: `HF_BUCKET` (default `johnwick3690/openwebui`), `BUCKET_PREFIX` (default `openwebui/data`), `BUCKET_MOUNT` (default `/bucket`), `BACKUP_INTERVAL` seconds (default `60`), `ENABLE_SIGNUP` (auto-`false` when admin secrets exist).

## What happens on every kind of restart ✔

| Event | What the setup does |
|---|---|
| **Restart Space** | Final sync on shutdown → boot → local disk kept if present, else restored from bucket → still logged in |
| **Factory rebuild** (= how you **update** Open WebUI) | Fresh disk → full restore from bucket → same users + chats, newest Open WebUI |
| **Sleep → wake** (free Spaces pause when idle) | Final sync before pause, restore/resume on wake |
| **Hard crash** | Worst case loses the last ≤ 60s of chat (BACKUP_INTERVAL); everything else restores |
| **First ever boot** | Bucket prefix empty → starts fresh, creates admin from secrets, backups begin |

To **update** Open WebUI later: **Settings → Factory rebuild**. Data comes back from the bucket. Pin `ARG OPENWEBUI_TAG=v0.x.y` in the Dockerfile if you want reproducible builds instead of latest.

## Verify it's working (2 minutes)

1. **Logs → Container**: look for `[persist]` lines — backend detection, then `No backup in bucket yet (first ever boot)` the first time.
2. Log in with your admin email/password, send a test chat.
3. Open your bucket page → **Files** tab: within ~1 minute you'll see `openwebui/data/webui.db` appear. That's your backup, visible in the browser.
4. **Settings → Factory rebuild**. After it's up: logs show `Restore complete`, your login works, the test chat is there.

Pass that round-trip once and every future restart is covered.

## Notes & limits

- **Run exactly one Space** against `openwebui/data`. A second instance would overwrite the first's backups — duplicate the Space? Give it its own `BUCKET_PREFIX`.
- The live database runs on fast local disk; only consistent snapshots go to the bucket (SQLite directly on network storage is slow and corruption-prone — this design avoids that).
- Chats, users, hashed passwords, and settings all live in `webui.db` → all backed up. Uploads are backed up as plain files. RAG vector indexes are rebuilt if you re-add documents; they're not synced.
- Rotate `HF_TOKEN` anytime in settings; the Space restarts and picks it up.
- Nothing secret is in this repo or the image — safe to keep the Space public while the bucket stays private.
