const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const headers = {
  "content-type": "application/json; charset=utf-8",
};

type Role = "admin" | "viewer";

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers });
}

function normalizeEmail(value: unknown) {
  return String(value ?? "").trim().toLowerCase();
}

function normalizeRole(value: unknown): Role {
  return value === "admin" ? "admin" : "viewer";
}

function wait(milliseconds: number) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function isRetryableStatus(status: number) {
  return status === 502 || status === 503 || status === 504;
}

async function supabaseFetch(
  path: string,
  init: RequestInit = {},
  options: { retryable?: boolean } = {},
) {
  const maxAttempts = options.retryable ? 3 : 1;
  let lastError: unknown;

  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    try {
      const response = await fetch(`${SUPABASE_URL}${path}`, {
        ...init,
        headers: {
          apikey: SERVICE_ROLE_KEY,
          authorization: `Bearer ${SERVICE_ROLE_KEY}`,
          "content-type": "application/json",
          ...(init.headers ?? {}),
        },
      });
      const text = await response.text();
      const body = text ? JSON.parse(text) : {};
      if (!response.ok) {
        if (options.retryable && isRetryableStatus(response.status) && attempt < maxAttempts) {
          await wait(attempt * 250);
          continue;
        }
        throw new Error(JSON.stringify(body));
      }
      return body;
    } catch (error) {
      lastError = error;
      if (!options.retryable || attempt >= maxAttempts) {
        throw error;
      }
      console.warn(`Supabase request failed, retrying (${attempt}/${maxAttempts})`, error);
      await wait(attempt * 250);
    }
  }

  throw lastError instanceof Error ? lastError : new Error("Supabase request failed");
}

async function currentUser(request: Request) {
  const authorization = request.headers.get("authorization") ?? "";
  if (!authorization.toLowerCase().startsWith("bearer ")) {
    return null;
  }
  return await supabaseFetch(
    "/auth/v1/user",
    { headers: { authorization } },
    { retryable: true },
  );
}

async function listUsers() {
  const body = await supabaseFetch(
    "/auth/v1/admin/users?per_page=1000",
    {},
    { retryable: true },
  );
  const users = Array.isArray(body.users) ? body.users : [];
  return users.map((user) => ({
    id: user.id,
    email: normalizeEmail(user.email),
    role: normalizeRole(user.app_metadata?.app_role),
  }));
}

async function findUserByEmail(email: string) {
  const users = await listUsers();
  return users.find((user) => user.email === email) ?? null;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return json(405, { message: "Method not allowed" });
  }
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY) {
    return json(500, { message: "Account admin function is not configured" });
  }

  try {
    const requester = await currentUser(request);
    const requesterRole = requester?.app_metadata?.app_role;
    const requesterEmail = normalizeEmail(requester?.email);
    if (requesterRole !== "admin" || requesterEmail !== "admin@jiemei.com") {
      return json(403, { message: "只有主管理员可以管理账号" });
    }

    const input = await request.json().catch(() => ({}));
    const action = String(input.action ?? "");
    if (action === "list") {
      return json(200, { accounts: await listUsers() });
    }

    const email = normalizeEmail(input.email);
    if (!email || !email.includes("@")) {
      return json(400, { message: "Invalid email" });
    }

    if (action === "create") {
      const password = String(input.password ?? "");
      if (password.length < 6) {
        return json(400, { message: "Password must be at least 6 characters" });
      }
      const role = normalizeRole(input.role);
      await supabaseFetch("/auth/v1/admin/users", {
        method: "POST",
        body: JSON.stringify({
          email,
          password,
          email_confirm: true,
          app_metadata: { app_role: role },
        }),
      });
      return json(200, { ok: true });
    }

    const user = await findUserByEmail(email);
    if (!user) {
      return json(404, { message: "Account not found" });
    }

    if (action === "updatePassword") {
      const password = String(input.password ?? "");
      if (password.length < 6) {
        return json(400, { message: "Password must be at least 6 characters" });
      }
      await supabaseFetch(`/auth/v1/admin/users/${user.id}`, {
        method: "PUT",
        body: JSON.stringify({ password }),
      });
      return json(200, { ok: true });
    }

    if (action === "delete") {
      if (email === requesterEmail) {
        return json(400, { message: "Cannot delete current admin account" });
      }
      await supabaseFetch(`/auth/v1/admin/users/${user.id}`, {
        method: "DELETE",
      });
      return json(200, { ok: true });
    }

    return json(400, { message: "Unknown action" });
  } catch (error) {
    const message = error instanceof Error ? error.message : "$error";
    if (message.toLowerCase().includes("connection reset") ||
        message.toLowerCase().includes("fetch failed")) {
      return json(503, { message: "账号管理服务暂时连接失败，请稍后重试" });
    }
    return json(500, { message });
  }
});
