# PinDrop Supporter Key Verification Worker

Optional zero-cost Cloudflare Worker for verifying PinDrop Supporter keys issued after UPI or Base USDC donations.

## Deploy

1. Install Wrangler: `npm i -g wrangler`
2. Login: `wrangler login`
3. Create KV namespace: `wrangler kv namespace create KEYS`
4. Uncomment `[[kv_namespaces]]` in `wrangler.toml` and paste the returned `id`
5. Deploy: `wrangler deploy`
6. Paste your worker URL (`https://<name>.<subdomain>.workers.dev/verify`) into `ProManager.verifyEndpointURL` in `App/ProManager.swift`

## Issue a Supporter Key

```bash
wrangler kv key put --binding=KEYS "PD-1234-ABCD" '{"active":true,"note":"UPI/Base ref"}'
```
