# Deploy to Hostinger

TeamPath needs a Hostinger **VPS**. Shared, Cloud and website-builder plans won't work: the app is three long-running
containers (web, worker, PostgreSQL). Aim for 4 GB of RAM or more, and 8 GB if you turn on antivirus scanning.

Replace `learn.example.com`, `YOUR_VPS_IP` and `sukarnar/teampath` with your own values where needed.

## 1. Server and Traefik

Traefik receives web traffic and gets the HTTPS certificate. Connect with `ssh root@YOUR_VPS_IP` (or hPanel → VPS →
Browser terminal) and check what is there:

```bash
docker ps
```

- **A `traefik` container is listed:** go on to step 2.
- **Docker is there but no Traefik:** in hPanel, open your VPS → Docker Manager and deploy the Traefik project template.
- **`docker: command not found`:** install Docker from hPanel's Docker Manager first. Don't change the operating system
  template on a server that already hosts something: that erases it.

Allow ports 22, 80 and 443 in the hPanel VPS firewall, if you use it.

## 2. DNS

In hPanel → Domains → DNS, add an **A** record: name `learn`, value `YOUR_VPS_IP`. If the name also has an AAAA
record that isn't this server's, delete it. Check it before step 5, because the certificate request needs it:

```bash
getent hosts learn.example.com
```

Use a subdomain. The app sends an HSTS header with `includeSubDomains`, so on a bare domain (`example.com`) it would
force HTTPS on every other subdomain too.

## 3. Mailbox

Production sign-up, invitations and password resets all send email. Create a mailbox such as `no-reply@example.com` in
hPanel → Emails. The app uses `smtp.hostinger.com` on port **587** (port 465 is not supported).

## 4. Prepare the app directory

```bash
git clone https://github.com/sukarnar/teampath.git /opt/teampath
cd /opt/teampath
./scripts/setup-env.sh
```

The script asks for the domain and mailbox, generates all the secrets into `.env`, and reads the Traefik settings from
the running container. Copy `ENCRYPTION_KEY` and `BACKUP_PASSPHRASE` from `.env` into your password manager.

If the repository is private, cloning needs a read-only deploy key (GitHub → repository → Settings → Deploy keys).

## 5. Let GitHub deploy

Create a key used only for deployments, on the VPS:

```bash
ssh-keygen -t ed25519 -N "" -C teampath-deploy -f ~/.ssh/teampath_deploy
cat ~/.ssh/teampath_deploy.pub >> ~/.ssh/authorized_keys
cat ~/.ssh/teampath_deploy
```

In GitHub → repository → Settings → Secrets and variables → Actions, add:

| Secret | Value |
|---|---|
| `VPS_HOST` | your VPS IP |
| `VPS_USER` | `root`, or another user that can run Docker and write to `/opt/teampath` |
| `VPS_SSH_KEY` | the whole private key printed above, including the BEGIN and END lines |
| `VPS_APP_DIR` | `/opt/teampath` |

Then delete the private key from the server: `rm ~/.ssh/teampath_deploy`.

Push to `main`, or use Actions → Build and deploy → Run workflow. It tests the code, builds and scans the images,
starts the whole production stack once as a check, then deploys.

## 6. First sign-in

```bash
cd /opt/teampath
docker compose ps
docker compose exec app /entrypoint.sh cli create-platform-admin you@example.com "Your Name"
```

Open `https://learn.example.com`, sign in, and turn on two-step verification.

## 7. Backups

Run one backup by hand, then schedule it with `crontab -e`:

```bash
cd /opt/teampath && ./scripts/backup.sh
```

```
15 3 * * * cd /opt/teampath && ./scripts/backup.sh >> backups/backup.log 2>&1
```

Copy `backups/` somewhere off the server as well.

## If something goes wrong

| Symptom | Check |
|---|---|
| 404 from Traefik | `docker compose ps` shows `app` healthy, and `TRAEFIK_NETWORK` in `.env` is a network Traefik is on |
| 504 from Traefik | Same network check, then `docker compose up -d` |
| Certificate warning | DNS points to the VPS, ports 80 and 443 are open, and `TRAEFIK_CERTRESOLVER` matches; then `docker logs` on Traefik |
| `app` keeps restarting | `docker compose logs --tail 50 app` |
| Emails don't arrive | `docker compose logs app`, and the `SMTP_` lines in `.env` (restart with `docker compose up -d`) |
| Large uploads stop after a minute | Traefik's read timeout: raise `--entrypoints.websecure.transport.respondingTimeouts.readTimeout` in the Traefik project |

To roll back, set `APP_TAG` in `.env` to an earlier `sha-…` tag and run `docker compose up -d`. Database migrations are
not undone, so restore a backup if the newer version changed the database.
