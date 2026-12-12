import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const routes = new Set([
  "CIDCO",
  "Satpur",
  "Gangapur Road",
  "College Road",
  "Panchavati",
  "Nashik Road",
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function getCorsHeaders(request: Request): Record<string, string> {
  const origin = request.headers.get("Origin");
  const allowedOrigins = new Set([
    Deno.env.get("APP_ORIGIN"),
    "https://localhost",
    "capacitor://localhost",
  ].filter((value): value is string => Boolean(value)));
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  if (origin && allowedOrigins.has(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
  }
  return headers;
}

Deno.serve(async (request: Request) => {
  const corsHeaders = getCorsHeaders(request);
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return Response.json({ error: "Method not allowed." }, { status: 405, headers: corsHeaders });
  }

  const authorization = request.headers.get("Authorization");
  if (!authorization) {
    return Response.json({ error: "Authentication required." }, { status: 401, headers: corsHeaders });
  }

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceRoleKey) {
    return Response.json({ error: "Invitation service is not configured." }, { status: 500, headers: corsHeaders });
  }

  const callerClient = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user: caller }, error: callerError } = await callerClient.auth.getUser();
  if (callerError || !caller) {
    return Response.json({ error: "Invalid session." }, { status: 401, headers: corsHeaders });
  }

  const adminClient = createClient(url, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: callerProfile, error: profileError } = await adminClient
    .from("profiles")
    .select("role,is_active")
    .eq("id", caller.id)
    .maybeSingle();
  if (profileError) {
    console.error("Could not verify inviter role:", profileError.message);
    return Response.json({ error: "Could not verify administrator access." }, { status: 500, headers: corsHeaders });
  }
  if (callerProfile?.role !== "admin" || !callerProfile.is_active) {
    return Response.json({ error: "Only an active admin can invite users." }, { status: 403, headers: corsHeaders });
  }

  let input: unknown;
  try {
    input = await request.json();
  } catch {
    return Response.json({ error: "Invalid JSON request." }, { status: 400, headers: corsHeaders });
  }
  if (!isRecord(input)) {
    return Response.json({ error: "Request body must be a JSON object." }, { status: 400, headers: corsHeaders });
  }
  const name = typeof input.name === "string" ? input.name.trim() : "";
  const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
  const phone = typeof input.phone === "string" ? input.phone.replace(/\D/g, "") : "";
  const route = typeof input.route === "string" ? input.route : "";
  if (name.length < 1 || name.length > 120 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
      || !/^\d{10}$/.test(phone) || !routes.has(route)) {
    return Response.json({ error: "Provide a name, valid email, 10-digit mobile, and Nashik route." }, { status: 400, headers: corsHeaders });
  }
  const redirectTo = input.platform === "native"
    ? Deno.env.get("MOBILE_AUTH_REDIRECT")
    : Deno.env.get("APP_ORIGIN");
  if (!redirectTo) {
    return Response.json({ error: "The authentication redirect is not configured for this platform." }, { status: 500, headers: corsHeaders });
  }

  const { data: invitation, error: invitationError } = await adminClient
    .from("user_invitations")
    .insert({ email, full_name: name, phone, route, invited_by: caller.id })
    .select("id")
    .single();
  if (invitationError || !invitation) {
    console.error("Could not create salesperson invitation:", invitationError?.message ?? "No invitation returned.");
    return Response.json({ error: "An invitation could not be created. Check for an existing account or mobile number." }, { status: 409, headers: corsHeaders });
  }

  const { data, error } = await adminClient.auth.admin.inviteUserByEmail(email, { redirectTo });
  if (error || !data.user) {
    console.error("Salesperson invitation failed:", error?.message ?? "No user returned.");
    const { error: cleanupError } = await adminClient
      .from("user_invitations")
      .delete()
      .eq("id", invitation.id)
      .is("accepted_user_id", null);
    if (cleanupError) console.error("Could not remove failed invitation:", cleanupError.message);
    return Response.json({ error: "Invitation could not be sent. Check the email and try again." }, { status: 400, headers: corsHeaders });
  }

  const { error: auditError } = await adminClient.from("audit_logs").insert({
    actor_id: caller.id,
    action: "invite",
    entity_type: "profile",
    entity_id: data.user.id,
    details: { email, role: "salesperson" },
  });
  if (auditError) {
    console.error("Invitation audit record failed:", auditError.message);
    return Response.json({ error: "Invitation was sent, but its audit record could not be saved. Contact support." }, { status: 500, headers: corsHeaders });
  }

  return Response.json({ invited: true }, { status: 201, headers: corsHeaders });
});
