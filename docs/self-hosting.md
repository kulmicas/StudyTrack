# Self-hosting StudyTrack

StudyTrack is one Docker container with one volume. It runs on any machine you control: a small VPS (about €4–6 a month), a home server, a Raspberry Pi 4/5 or an old laptop that stays on. Everything it keeps lives in the `studytrack-data` volume.

You need:

- a Linux or macOS machine with **Docker** (with the compose plugin) and **git**;
- an **API key** from a supported AI provider: Anthropic, OpenAI, Gemini, OpenRouter or DeepSeek;
- for private access from your phone and laptop, **Tailscale** on this machine and on your devices (free for personal use).

## Install (private, over Tailscale)

This is the recommended way. Only devices on your tailnet can reach StudyTrack, and Tailscale provides HTTPS.

```sh
# 1. Docker and Tailscale (skip what you already have)
curl -fsSL https://get.docker.com | sh && sudo usermod -aG docker "$USER"   # then log out and back in
curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up

# 2. From the root of your StudyTrack checkout
script/install --tailscale
```

`script/install`:

1. writes `.env` with a fresh `SECRET_KEY_BASE`;
2. builds the image (a few minutes the first time);
3. starts the container on `127.0.0.1:3000`;
4. runs `tailscale serve`.

It then prints the `https://<machine>.<tailnet>.ts.net` address. Open it on any of your devices and finish setup.

If `tailscale serve` says HTTPS is off, enable **MagicDNS** and **HTTPS certificates** in the Tailscale admin console (DNS page) and run `script/install --tailscale` again.

**Save SECRET_KEY_BASE from the local .env file in your password manager.** It encrypts your AI key. Without it, a backup's saved AI settings can't be read.

To use StudyTrack only on the machine itself, run `script/install` without `--tailscale` and open http://localhost:3000.

StudyTrack is private-only (Tailscale or localhost) and has no password or public-internet mode. Don't expose port 3000 directly to the open internet.

It answers only to `localhost`, IP addresses and `*.ts.net` names, so a website open in your browser can't reach it through its own domain. If you use another private hostname, set `STUDYTRACK_HOSTS=that.hostname` in `.env` (separate several with commas) and run `script/install` again. If you put another proxy in front, it must send `X-Forwarded-Proto: https` for HTTPS requests, as `tailscale serve` does.

## Update

```sh
cd studytrack
git pull
script/install            # same flags as when you installed
```

Your data stays in the volume. Download a backup first (see below) before a big update.

## Back up and restore

- **Settings → Your data → Download** gives you one `.sqlite3` file with everything in it. Keep it private, and keep it somewhere other than the server. **Export as JSON** is for reading your data elsewhere and can't be restored.
- StudyTrack also saves a copy of the database every day it’s running, in `/rails/storage/backups`, and keeps the last 14. Download any of them under **Settings → Your data → Automatic backups**. They protect you from mistakes, not from losing the machine, so still keep a download somewhere else.
- To restore, upload a backup under **Restore a backup** and type `RESTORE`. StudyTrack restarts itself and keeps a safety copy of the current database in the volume. Restore clears integration tokens. Create replacements in Settings for each connected app. A backup from an earlier version is updated to this one first; one from a newer version needs StudyTrack updated. Saved AI settings need the original `SECRET_KEY_BASE`.
- To wipe everything and start again from `/setup`, use **Factory reset** under **Settings → Your data** and type `RESET`. StudyTrack saves a safety snapshot (`*.before-reset-*.sqlite3`) in `/rails/storage` before erasing the database.
- For a file-level copy of the volume: `docker compose cp studytrack:/rails/storage ./storage-copy`.

## Everyday commands

```sh
docker compose ps                  # is it running and healthy?
docker compose logs -f --tail 100  # what is it doing?
docker compose restart             # restart it
docker compose down                # stop it; the volume and your data stay
```

`docker compose down -v` **deletes your data.** Don't use `-v` unless that's what you want.

## Troubleshooting

- **"StudyTrack needs a volume mounted at /rails/storage".** You started the image without the compose file. Use `script/install`, or add `-v studytrack-data:/rails/storage` to `docker run`.
- **"cannot write to /rails/storage".** You replaced the named volume with a folder that belongs to root. Run `sudo chown -R 1000:1000 <that folder>`, or go back to the named volume.
- **The phone cannot reach StudyTrack.** Connect the phone to the same tailnet and open the HTTPS address printed by `tailscale serve status` on the server.
- **"StudyTrack doesn't answer to this address".** You opened it by a hostname it doesn't know. Use the `https://…ts.net` address or `http://localhost:3000`, or add the name to `STUDYTRACK_HOSTS`.
- **Port 3000 is taken.** Set `STUDYTRACK_PORT=3010` in `.env` and run `script/install` again (with `--tailscale`, it serves that port).

## Let a coding agent do it

Paste this into a coding agent that has a terminal on the machine (Claude Code, Codex and similar):

> Install StudyTrack on this machine and make it reachable only over my Tailscale tailnet. Follow `docs/self-hosting.md` in this checkout. Install Docker and Tailscale if needed, then run `script/install --tailscale`. Don't open any public ports. When it finishes, tell me the https://…ts.net address, and where I can retrieve SECRET_KEY_BASE locally to save it in my password manager. Keep the value out of chat and logs.

## How it fits together

- **The image** (`Dockerfile`) runs Thruster in front of Puma. Thruster serves on port 80 inside the container. The background job queue runs inside Puma, so there is no second process.
- **The volume** holds the SQLite database (the app's data, the queue, the cache and Cable), any staged restore, daily backups, and safety snapshots.
- **`.env`** holds `SECRET_KEY_BASE` (and optionally `STUDYTRACK_PORT`). See `.env.example`.
- **Startup** (`bin/docker-entrypoint`) refuses to run without a writable volume. It then applies any staged restore and migrates the database.

### Restore internals

A restore upload is validated and staged in the volume. A backup from an earlier version is migrated on the staged copy (`studytrack:migrate_backup`, in its own process) and then held to the current schema, so nothing is activated that this version can’t open. StudyTrack then stops Puma and its embedded queue gracefully, and Docker's `restart: unless-stopped` starts the container again. On startup, `bin/rails studytrack:prepare` saves a consistent copy of the current database as `*.before-restore-*.sqlite3` in the volume, applies the staged backup and runs `db:prepare`. To undo a restore, upload that safety copy through Settings. In development, `bin/dev` exits after a restore; run it again to finish.

If the app can't start and you have to replace the database by hand:

1. Stop every process and preserve the whole storage directory.
2. Move any old `-wal` and `-shm` files out along with the original database.
3. Install the snapshot and start with the saved `SECRET_KEY_BASE`.
