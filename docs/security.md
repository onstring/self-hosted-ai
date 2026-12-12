# Security notes

## What the setup does

- Services listen on `127.0.0.1` only. Caddy is the only public entry point.
- Caddy serves HTTPS with a Let's Encrypt certificate, renewed automatically. Plain HTTP redirects to HTTPS.
- Each service publishes only the paths it needs. For vLLM that is `/v1/*`, so its unauthenticated `/metrics`, `/health` and `/docs` pages stay private. Anything else gets a 404.
- API keys are 32 random bytes (`openssl rand -hex 32`), stored on the data disk in a file only the service user can read, and never committed.

## Request logs

- With `LOG_REQUESTS=1` (the vLLM default here), every public request is stored in full, including whatever text users send. Treat the log folder as sensitive: it can hold personal information or unpublished data.
- Log files are readable only by the service user, keys are recorded by label only, and files older than `LOG_RETENTION_DAYS` are deleted automatically.
- The IP address in each record comes from Caddy, which replaces any `X-Forwarded-For` header a caller sends, so callers can't fake it through the public endpoint.
- Tell users their requests are recorded, and agree a retention period with whoever is responsible for data governance.

## Limits

- Anyone who can log in to the VM can see vLLM's keys with `ps`, because vLLM takes them on its command line.
- Keys only allow or block a request. There is no per-user rate limiting or usage tracking. Add LiteLLM proxy or a Caddy rate-limit plugin if you need that.
- `*.sslip.io` hostnames depend on a free public DNS service. Use your own hostname (`DOMAIN` in `config.local.env`) for anything long-term.

## Before exposing a service

- Restrict TCP 443 in the security group to known IP ranges where you can.
- Check your organisation's security and data policies before opening a service to the internet or sending it sensitive data.
- Send keys to users privately, one key per user, so you can revoke one without affecting the others.
