import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function timestamp() {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Nairobi", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date());
  const value = (type: string) => parts.find((part) => part.type === type)?.value || "";
  return ["year", "month", "day", "hour", "minute", "second"].map(value).join("");
}

function currentMonth() {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Nairobi", year: "numeric", month: "2-digit",
  }).formatToParts(new Date());
  return `${parts.find((part) => part.type === "year")?.value}-${parts.find((part) => part.type === "month")?.value}-01`;
}

function nextPaidUntil(month: string) {
  const date = new Date(`${month}T00:00:00Z`);
  date.setUTCMonth(date.getUTCMonth() + 1);
  date.setUTCDate(4);
  return date.toISOString().slice(0, 10);
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ ok: false, message: "Use POST." }, 405);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
    if (new URL(supabaseUrl).host !== "sedzaagjqfsoxglcwyed.supabase.co" || !serviceKey) {
      return json({ ok: false, message: "Nyilora payment setup is incomplete." }, 503);
    }
    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const token = /^Bearer (.+)$/i.exec(req.headers.get("authorization") || "")?.[1];
    if (!token) return json({ ok: false, message: "Sign in to check the subscription." }, 401);
    const { data: auth, error: authError } = await admin.auth.getUser(token);
    if (authError || !auth.user) return json({ ok: false, message: "Your session has expired." }, 401);
    const { data: staff, error: staffError } = await admin.from("loan_staff")
      .select("business_id,role,is_active")
      .eq("auth_user_id", auth.user.id).maybeSingle();
    if (staffError) throw staffError;
    if (!staff?.is_active || !["admin", "branch_manager"].includes(staff.role)) {
      return json({ ok: false, message: "Only company administrators can check the subscription." }, 403);
    }

    const month = currentMonth();
    const { data: cycle, error: cycleError } = await admin.from("loan_billing_cycles")
      .select("id,business_id,billing_month,amount,status,checkout_request_id")
      .eq("business_id", staff.business_id).eq("billing_month", month).maybeSingle();
    if (cycleError) throw cycleError;
    if (!cycle) return json({ ok: true, paid: false, message: "No subscription payment request was found for this month." });
    if (cycle.status === "paid") return json({ ok: true, paid: true, message: "This month is already paid." });
    if (Number(cycle.amount) !== 3000 || !cycle.checkout_request_id) {
      return json({ ok: false, message: "The saved subscription payment request is incomplete." }, 409);
    }

    const shortcode = String(Deno.env.get("SERVICE_SHORTCODE") || "").trim();
    const consumerKey = String(Deno.env.get("SERVICE_CONSUMER_KEY") || "").trim();
    const consumerSecret = String(Deno.env.get("SERVICE_CONSUMER_SECRET") || "").trim();
    const passkey = String(Deno.env.get("SERVICE_PASSKEY") || "").trim();
    const mode = String(Deno.env.get("SERVICE_DARAJA_ENVIRONMENT") || "production").toLowerCase();
    if (!shortcode || !consumerKey || !consumerSecret || !passkey) {
      return json({ ok: false, message: "Owner Paybill credentials are incomplete." }, 503);
    }
    const baseUrl = mode === "sandbox" ? "https://sandbox.safaricom.co.ke" : "https://api.safaricom.co.ke";
    const oauthResponse = await fetch(`${baseUrl}/oauth/v1/generate?grant_type=client_credentials`, {
      headers: { Authorization: `Basic ${btoa(`${consumerKey}:${consumerSecret}`)}` },
      signal: AbortSignal.timeout(15000),
    });
    const oauth = await oauthResponse.json().catch(() => ({}));
    if (!oauthResponse.ok || !oauth.access_token) {
      return json({ ok: false, message: "Owner Paybill authentication failed." }, 502);
    }
    const ts = timestamp();
    const statusResponse = await fetch(`${baseUrl}/mpesa/stkpushquery/v1/query`, {
      method: "POST",
      headers: { Authorization: `Bearer ${oauth.access_token}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        BusinessShortCode: Number(shortcode),
        Password: btoa(`${shortcode}${passkey}${ts}`),
        Timestamp: ts,
        CheckoutRequestID: cycle.checkout_request_id,
      }),
      signal: AbortSignal.timeout(20000),
    });
    const result = await statusResponse.json().catch(() => ({}));
    if (!statusResponse.ok || result.errorCode || String(result.ResponseCode ?? "") !== "0") {
      return json({ ok: false, message: "Safaricom could not verify this payment yet. No new payment is needed; try Check payment later." }, 502);
    }
    if (String(result.ResultCode ?? "") !== "0") {
      return json({ ok: true, paid: false,
        message: result.ResultCode == null
          ? "Safaricom has not confirmed this payment yet. No new payment is needed."
          : "Safaricom did not confirm the saved payment request as successful." });
    }

    // STK status queries confirm the checkout, but do not return the M-Pesa
    // receipt. Leave receipt_number empty instead of inventing one.
    const { data: updated, error: updateError } = await admin.from("loan_billing_cycles")
      .update({ status: "paid", actual_amount: 3000, paid_at: new Date().toISOString(),
        paid_until: nextPaidUntil(month),
        result_description: "Verified with Safaricom STK status query; receipt pending callback reconciliation" })
      .eq("id", cycle.id).eq("business_id", staff.business_id)
      .neq("status", "paid")
      .select("id")
      .maybeSingle();
    if (updateError) throw updateError;
    if (!updated) {
      const latest = await admin.from("loan_billing_cycles").select("status")
        .eq("id", cycle.id).eq("business_id", staff.business_id).maybeSingle();
      if (latest.error) throw latest.error;
      if (latest.data?.status !== "paid") {
        return json({ ok: false, message: "Safaricom confirmed the payment, but the billing record could not be updated." }, 500);
      }
    }
    return json({ ok: true, paid: true,
      message: updated ? "Safaricom confirmed the subscription payment." : "Subscription payment already confirmed." });
  } catch (error) {
    console.error("Subscription status check failed", error instanceof Error ? error.message : String(error));
    return json({ ok: false, message: "Could not check the payment. Review the Edge Function logs." }, 500);
  }
});
