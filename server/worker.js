// Minimal Cloudflare Worker for PinDrop Supporter key verification.
// Bind a KV namespace named `KEYS` in wrangler.toml (free tier: 100k req/day).
//
// Add a key via Wrangler:
//   npx wrangler kv key put --binding=KEYS "PD-XXXX-XXXX" '{"active":true,"note":"UPI ref"}'
//
// Verify endpoint:
//   POST /verify  { "key": "PD-XXXX-XXXX" }
//   Response:     { "valid": true }

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    if (url.pathname === "/verify" && request.method === "POST") {
      let body;
      try {
        body = await request.json();
      } catch {
        return json({ valid: false, message: "Invalid JSON body." }, 400);
      }

      const rawKey = typeof body?.key === "string" ? body.key.trim().toUpperCase() : "";
      if (rawKey.length < 8) {
        return json({ valid: false, message: "Invalid supporter key format." }, 400);
      }

      const record = await env.KEYS.get(rawKey, { type: "json" });
      if (!record || record.active !== true) {
        return json({ valid: false, message: "Supporter key not found or inactive." }, 200);
      }

      return json({ valid: true }, 200);
    }

    return json({ ok: true, service: "pindrop-supporter-verify" }, 200);
  },
};

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type",
  };
}

function json(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "Content-Type": "application/json", ...corsHeaders() },
  });
}
