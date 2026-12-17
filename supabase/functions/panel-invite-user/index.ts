import { createClient } from "npm:@supabase/supabase-js@2.49.8";

const origin = "https://boutiqueladosur.github.io";
const redirectTo = origin + "/TIMELESSTCO/admin.html?invite=1";
const cors = {
  "Access-Control-Allow-Origin": origin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" }
  });
}
Deno.serve(async (req: Request) => {
  if (req.headers.get("Origin") && req.headers.get("Origin") !== origin)
    return reply(403, { error: "Origen no permitido" });
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return reply(405, { error: "Método no permitido" });
  const bearer = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+$/i.test(bearer)) return reply(401, { error: "Sesión requerida" });
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const caller = createClient(url, anon, {
      global: { headers: { Authorization: bearer } },
      auth: { persistSession: false, autoRefreshToken: false }
    });
    const { data: userData, error: userError } = await caller.auth.getUser(bearer.replace(/^Bearer\s+/i, ""));
    if (userError || !userData.user) return reply(401, { error: "Sesión inválida" });
    const body = await req.json();
    const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
    const name = typeof body.name === "string" ? body.name.trim() : "";
    const role = body.role;
    if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
        !name || name.length > 120 || !["admin", "editor"].includes(role))
      return reply(400, { error: "Datos inválidos" });
    const args = { p_user_id: null, p_email: email, p_name: name, p_role: role, p_active: true };
    // This RPC checks the caller's active Super Admin role and AAL2 before any invitation.
    const first = await caller.rpc("panel_set_user", args);
    if (first.error) {
      if (first.error.code === "42501") return reply(403, { error: "Tu sesión administrativa venció o no tiene permiso." });
      if (first.error.code === "22023") return reply(400, { error: first.error.message });
      if (first.error.code === "PT403" || first.error.code === "PT409")
        return reply(first.error.code === "PT403" ? 403 : 409, { error: first.error.message });
      return reply(400, { error: "No se pudo asignar el perfil. Revisa si la cuenta ya existe." });
    }
    if (first.data?.found) return reply(200, { ok: true, invited: false });
    const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const invite = await admin.auth.admin.inviteUserByEmail(email, { redirectTo });
    if (invite.error) return reply(400, { error: "No se pudo enviar la invitación. Revisa el correo y la configuración de Auth." });
    const assigned = await caller.rpc("panel_set_user", args);
    if (assigned.error || !assigned.data?.found)
      return reply(409, { error: "Se envió la invitación, pero falta asignar el perfil. Reintenta con el mismo correo." });
    return reply(200, { ok: true, invited: true });
  } catch {
    return reply(400, { error: "No se pudo completar la solicitud." });
  }
});