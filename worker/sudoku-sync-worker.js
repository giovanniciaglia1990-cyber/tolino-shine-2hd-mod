// Riferimento Cloudflare Worker per Sync Tool Custom (Sudoku pilota + estendibile ad altri tool)
// Bindings richiesti su Cloudflare:
//   - KV Namespace: SUDOKU_KV
//   - Secret:       SUDOKU_SYNC_TOKEN

const STATE_KEY = "sudoku_state_v1";
const ROUTE = "/api/sudoku/state";

function jsonResponse(body, status = 200) {
  return new Response(typeof body === "string" ? body : JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

function isAuthorized(request, env) {
  const expected = env.SUDOKU_SYNC_TOKEN;
  if (!expected) return false;
  const auth = request.headers.get("Authorization") || "";
  return auth === `Bearer ${expected}`;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (url.pathname !== ROUTE) {
      return jsonResponse({ error: "Not found" }, 404);
    }

    if (!isAuthorized(request, env)) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }

    if (request.method === "GET") {
      const saved = await env.SUDOKU_KV.get(STATE_KEY);
      if (!saved) return jsonResponse({ error: "Empty" }, 404);
      return jsonResponse(saved, 200);
    }

    if (request.method === "PUT") {
      let incoming;
      try {
        incoming = await request.json();
      } catch {
        return jsonResponse({ error: "Invalid JSON" }, 400);
      }

      const existingRaw = await env.SUDOKU_KV.get(STATE_KEY);
      if (existingRaw) {
        try {
          const existing = JSON.parse(existingRaw);
          const incTs = Number(incoming.updated_at || 0);
          const extTs = Number(existing.updated_at || 0);
          if (incTs < extTs) {
            return jsonResponse(existingRaw, 409);
          }
        } catch {
          // Sovrascrive eventuale record corrotto
        }
      }

      await env.SUDOKU_KV.put(STATE_KEY, JSON.stringify(incoming));
      return jsonResponse({ ok: true, updated_at: incoming.updated_at || 0 }, 200);
    }

    return jsonResponse({ error: "Method not allowed" }, 405);
  },
};
