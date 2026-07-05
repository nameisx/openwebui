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

Stock Open WebUI (exact same login + chat UI) on a **public** Space, with everything backed up into the **`backup/` folder** of your private Hugging Face Storage Bucket `johnwick3690/openwebui`:

```
hf://buckets/johnwick3690/openwebui/backup/webui.db    ← users, passwords, ALL chats, in-app model keys
hf://buckets/johnwick3690/openwebui/backup/uploads/    ← file uploads
```

Note: HF Storage Buckets have **no S3 API** (it's on their roadmap, not live), so there are no S3 access keys — never add `S3_*` secrets. This setup talks to the bucket the native HF way. Space disks are wiped on restart, so the entrypoint restores your data from `backup/` on boot, takes a crash-safe SQLite snapshot + syncs it every 60 seconds while running, and does a final sync on shutdown.

## Why an HF_TOKEN?

Your bucket is **private**, and the Space is effectively a separate computer knocking on its door. The token is how the Space proves "I'm johnwick3690, let me in" — without it, Hugging Face correctly refuses all access to private storage. It's stored as a Space secret, so it's never visible in this public repo.

**Which token type to choose** at [hf.co/settings/tokens](https://huggingface.co/settings/tokens) → *Create new token*:

- **Fine-grained** (recommended — least privilege, safest if ever leaked):
  - Under **Repositories**, search and select only your bucket **`johnwick3690/openwebui`**
  - Tick **Read access to contents of selected repos** and **Write access to contents/settings of selected repos**
  - Leave everything else (inference, billing, org, webhooks…) unticked
  - If the bucket doesn't appear in the repo picker on your account, tick the "…all repos under your personal namespace" read + write boxes instead
- **Write** (classic): one click, full account access — works fine, just broader than needed.

## Files in this repo (all 3 at repo root)

| File | Job |
|---|---|
| `Dockerfile` | Stock Open WebUI image + the official `hf` CLI in an isolated venv |
| `entrypoint.sh` | Restore from `backup/` → run Open WebUI → periodic + shutdown backups |
| `README.md` | This file — the frontmatter above configures the Space (Docker, port 8080) |

## Setup

**1. Upload the 3 files** to your Docker-SDK Space (replace old ones — same names).

**2. Remove any `S3_*` secrets** if present.

**3. Add these secrets** in Space **Settings → Variables and secrets**:

| Secret | Required? | Value |
|---|---|---|
| `HF_TOKEN` | ✅ | the token from the section above |
| `WEBUI_SECRET_KEY` | ✅ | any long random string (40+ chars) — fixed key = you stay logged in across restarts |
| `WEBUI_ADMIN_EMAIL` | ✅ recommended | your login email — admin auto-created on first boot, hidden in secrets |
| `WEBUI_ADMIN_PASSWORD` | ✅ recommended | strong password — seeds the admin once; sign-ups then auto-lock |
| `OPENAI_API_KEY` | ❌ optional | **Not needed.** Add models inside Open WebUI instead (see below). Setting it merely pre-fills one connection. |

**Models & API keys — the normal Open WebUI way.** After logging in, open **Admin Panel → Settings → Connections** and add as many providers as you want (OpenAI, OpenRouter, Groq, Gemini, Mistral, a remote Ollama URL…), each with its own key — exactly like stock Open WebUI. All of it is saved in `webui.db`, which is what gets backed up, so **every model connection and key survives restarts and updates** automatically. Keys pasted there live in your private backup, never in this public repo.

**Optional upgrade — mount the bucket instead of a token.** If a volume is mounted at `/bucket`, the script auto-detects it, prefers it, and `HF_TOKEN` is no longer needed for storage. From any machine with the `hf` CLI (`pip install -U "huggingface_hub[cli]"`, then `hf auth login`):

```bash
hf spaces volumes set johnwick3690/YOUR-SPACE-NAME -v hf://buckets/johnwick3690/openwebui:/bucket
```

Optional variables: `HF_BUCKET` (default `johnwick3690/openwebui`), `BUCKET_PREFIX` (default `backup`), `BUCKET_MOUNT` (default `/bucket`), `BACKUP_INTERVAL` seconds (default `60`), `ENABLE_SIGNUP` (auto-`false` when admin secrets exist).

## What happens on every kind of restart ✔

| Event | What the setup does |
|---|---|
| **Restart Space** | Final sync on shutdown → boot → local disk kept if present, else restored from `backup/` → still logged in |
| **Factory rebuild** (= how you **update** Open WebUI) | Fresh disk → full restore from `backup/` → same users, chats, and model connections, newest Open WebUI |
| **Sleep → wake** (free Spaces pause when idle) | Final sync before pause, restore/resume on wake |
| **Hard crash** | Worst case loses the last ≤ 60s of chat; everything else restores |
| **First ever boot** | `backup/` empty → starts fresh, creates admin from secrets, backups begin |

To **update** Open WebUI later: **Settings → Factory rebuild** — data and model keys come back from `backup/`.

## Verify it's working (2 minutes)

1. **Logs → Container**: look for `[persist]` lines — backend detection, then `No backup in bucket yet (first ever boot)` the first time.
2. Log in with your admin email/password, send a test chat.
3. Open your bucket page → **Files** tab: within ~1 minute `backup/webui.db` appears. That's your backup, visible in the browser.
4. **Settings → Factory rebuild**. After it's up: logs show `Restore complete`, your login works, the test chat is there.

Pass that round-trip once and every future restart is covered.

## Notes & limits

- **Run exactly one Space** against `backup/`. Duplicate the Space? Give it its own `BUCKET_PREFIX`.
- The live database runs on fast local disk; only consistent snapshots go to the bucket (SQLite directly on network storage is slow and corruption-prone — this design avoids that).
- Chats, users, hashed passwords, settings, and in-app model connections/keys all live in `webui.db` → all backed up. Uploads are backed up as plain files. RAG vector indexes are rebuilt if you re-add documents.
- Rotate `HF_TOKEN` or any key anytime in settings; the Space restarts and picks it up.
- Nothing secret is in this repo or the image — safe to keep the Space public while the bucket stays private.