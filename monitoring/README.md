# Monitoring

Set these environment variables on each Portainer stack (names only; values
live in Portainer):

```bash
# Stack: beszel (beszel-compose.yaml) - filled in after first hub launch
BESZEL_TOKEN=
BESZEL_KEY=

# Stack: monitor (monitoring-compose.yaml) - stopped, replaced by Beszel
PUID=
PGID=
INFLUXDB_USERNAME=
INFLUXDB_PASSWORD=
INFLUXDB_ORG=
INFLUXDB_BUCKET=
INFLUXDB_TOKEN=
GRAFANA_ADMIN_USER=
GRAFANA_ADMIN_PASSWORD=
SMTP_HOST=
SMTP_FROM=
SMTP_SECURITY=
SMTP_USER=
SMTP_PASSWORD=
ALERT_EMAIL=
SLACK_WEBHOOK_URL=
SLACK_CHANNEL=
WEBHOOK_URL=
TZ=
```

---

## Beszel

Lightweight alternative to the Prometheus/Grafana stack. Two services in
`beszel-compose.yaml`: the **hub** (dashboard, `:8090`) and the **agent**
(metrics collector, `host` network so it reads real host stats).

### Setup

1. Start the hub first:

   ```bash
   docker compose -f beszel-compose.yaml up -d beszel
   ```

2. Open `http://<server-ip>:8090`, create the admin account.

3. Click **Add System**. Choose the **Docker** / WebSocket option. The hub
   shows a `TOKEN` and a public `KEY`. Copy both into `.env`:

   ```bash
   BESZEL_TOKEN=<token from hub>
   BESZEL_KEY=ssh-ed25519 AAAA... <key from hub>
   ```

4. Start the agent:

   ```bash
   docker compose -f beszel-compose.yaml up -d beszel-agent
   ```

The system goes green in the hub within ~15s. To monitor extra hosts, run
another `beszel-agent` there with the same `HUB_URL` and its own token/key.
