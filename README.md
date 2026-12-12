# self-hosted-ai

Scripts to deploy and run AI services on your own GPU servers, each behind HTTPS with API keys.

| Service | What it does |
|---|---|
| [`services/vllm`](services/vllm/) | Serves models with [vLLM](https://docs.vllm.ai/), one systemd service per model. Includes a preset for the [vLLM Semantic Router Decision 3.0](https://recipes.vllm.ai/vllm-sr/d3) model. |

## Quick start

On an Ubuntu 24.04 VM with an NVIDIA GPU, a large disk at `/mnt`, and TCP 80 and 443 open in the security group:

```bash
git clone <this repo> ~/self-hosted-ai && cd ~/self-hosted-ai
services/vllm/deploy.sh d3
services/vllm/keys.sh show user1      # the first API key, created by the deploy
```

The service is then at `https://<public-ip-with-dashes>.sslip.io/v1`. See [`services/vllm/README.md`](services/vllm/README.md) for details.

## Layout

```
config.env           host-wide settings (DOMAIN); override in config.local.env (git-ignored)
common/              shared by every service
  lib.sh             config loading, templates, helpers
  keys.sh            API key management
  caddy/             HTTPS: one site, each service adds its routes to /etc/caddy/routes/
services/<name>/     one folder per service, each with its own deploy.sh and README.md
examples/            client code for people using the services
docs/                notes that apply across services
```

## Adding a service

1. Create `services/<name>/` with a `deploy.sh` that sources `common/lib.sh` and `common/caddy/setup.sh`.
2. Keep the service on `127.0.0.1` and publish it with `caddy_route <name> <file>`, using a path no other service uses.
3. Keep secrets and large files on the data disk, never in the repo.

## Security

See [`docs/security.md`](docs/security.md).

## Licence

MIT. See [LICENSE](LICENSE).
