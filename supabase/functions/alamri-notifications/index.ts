import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.8";
import {
  buildMineralApprovedPasskeyEmail,
  buildMineralRejectedOrRevokedEmail,
  buildMineralRequestAdminEmail,
} from "./templates.ts";

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const FROM_EMAIL = "Al-Amri Geo Platform <noreply@webapp.alamrigeo.com>";
const DEFAULT_ADMIN_FALLBACK_EMAIL = "alamri.geo@gmail.com";

const MINERAL_LABELS: Record<string, string> = {
  Gold: "Gold (الذهب)",
  Limestone: "Limestone (الحجر الجيري)",
  Zinc: "Zinc (الزنك)",
  Copper: "Copper (النحاس)",
  Marble: "Marble (الرخام)",
  Bauxite: "Bauxite (البوكسيت)",
  Phosphate: "Phosphate (الفوسفات)",
  Sandstone: "Sandstone (الحجر الرملي)",
  SilicaSand: "Silica Sand (رمل السيليكا)",
  Aluminium: "Aluminum (الألومنيوم)",
  Uranium: "Uranium (اليورانيوم)",
};

function mineralLabel(key: string): string {
  return MINERAL_LABELS[key] ?? key;
}

function extractRequestMinerals(row: Record<string, unknown>): string[] {
  const arr = Array.isArray(row.requested_minerals)
    ? row.requested_minerals.map((x) => String(x).trim()).filter(Boolean)
    : [];
  if (arr.length > 0) {
    return Array.from(new Set(arr));
  }
  const single = String(row.mineral_key ?? "").trim();
  return single ? [single] : [];
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function formatDateReadable(isoOrDate: string | Date): string {
  const dt = typeof isoOrDate === "string" ? new Date(isoOrDate) : isoOrDate;
  if (Number.isNaN(dt.getTime())) return String(isoOrDate);
  try {
    return `${dt.toISOString().replace("T", " ").slice(0, 16)} UTC`;
  } catch {
    return dt.toISOString();
  }
}

function generateSecurePasskey(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint8Array(12);
  crypto.getRandomValues(bytes);
  let raw = "";
  for (let i = 0; i < bytes.length; i++) {
    raw += alphabet[bytes[i] % alphabet.length];
  }
  return `ALM-${raw.slice(0, 4)}-${raw.slice(4, 8)}-${raw.slice(8, 12)}`;
}

async function sha256Hex(input: string): Promise<string> {
  const data = new TextEncoder().encode(input);
  const hashBuffer = await crypto.subtle.digest("SHA-256", data);
  const bytes = new Uint8Array(hashBuffer);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

type AdminClient = ReturnType<typeof createClient>;

async function resolveAdminRecipientEmails(
  supabaseAdmin: AdminClient
): Promise<string[]> {
  const recipients = new Set<string>();
  const envAdmin = Deno.env.get("ADMIN_NOTIFICATION_EMAIL")?.trim();
  if (envAdmin) recipients.add(envAdmin);

  const { data: admins } = await supabaseAdmin
    .from("admin_users")
    .select("email")
    .eq("is_active", true);

  for (const row of admins ?? []) {
    const email = (row.email ?? "").trim();
    if (email && !email.toLowerCase().endsWith("@flutter.com")) {
      recipients.add(email);
    }
  }

  recipients.add(DEFAULT_ADMIN_FALLBACK_EMAIL);
  return Array.from(recipients);
}

async function sendAndLogEmail(params: {
  supabaseAdmin: AdminClient;
  resendApiKey: string;
  eventType: string;
  idempotencyKey: string;
  to: string[];
  subject: string;
  html: string;
  text?: string;
  relatedUserId?: string | null;
  relatedRequestId?: string | null;
  forceRetry?: boolean;
}): Promise<{
  email_sent: boolean;
  duplicate_prevented?: boolean;
  email_error?: string;
  notification_id?: string;
  provider_message_id?: string;
}> {
  const cleanTo = Array.from(
    new Set(params.to.map((e) => e.trim()).filter(Boolean))
  );
  if (cleanTo.length === 0) {
    return { email_sent: false, email_error: "No recipient emails configured." };
  }

  const { data: existing } = await params.supabaseAdmin
    .from("email_notification_logs")
    .select("id, status, provider_message_id, attempts")
    .eq("idempotency_key", params.idempotencyKey)
    .maybeSingle();

  if (existing && existing.status === "Sent" && !params.forceRetry) {
    return {
      email_sent: true,
      duplicate_prevented: true,
      notification_id: existing.id,
      provider_message_id: existing.provider_message_id ?? undefined,
    };
  }

  let logId = existing?.id as string | undefined;
  if (!logId) {
    const { data: inserted } = await params.supabaseAdmin
      .from("email_notification_logs")
      .insert({
        event_type: params.eventType,
        idempotency_key: params.idempotencyKey,
        recipient_email: cleanTo.join(", "),
        subject: params.subject,
        related_user_id: params.relatedUserId ?? null,
        related_request_id: params.relatedRequestId ?? null,
        status: "Pending",
        attempts: 1,
      })
      .select("id")
      .single();
    logId = inserted?.id;
  } else {
    await params.supabaseAdmin
      .from("email_notification_logs")
      .update({
        attempts: Number(existing?.attempts ?? 1) + 1,
        status: "Pending",
        error_message: null,
      })
      .eq("id", logId);
  }

  if (!params.resendApiKey) {
    const errMsg = "RESEND_API_KEY secret is not configured on Supabase.";
    if (logId) {
      await params.supabaseAdmin
        .from("email_notification_logs")
        .update({ status: "Failed", error_message: errMsg })
        .eq("id", logId);
    }
    return { email_sent: false, email_error: errMsg, notification_id: logId };
  }

  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${params.resendApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: FROM_EMAIL,
        to: cleanTo,
        subject: params.subject,
        html: params.html,
        ...(params.text ? { text: params.text } : {}),
      }),
    });

    const resJson = await res.json().catch(() => ({}));
    if (!res.ok) {
      const errMsg =
        typeof resJson?.message === "string"
          ? resJson.message
          : `Resend HTTP ${res.status}`;
      if (logId) {
        await params.supabaseAdmin
          .from("email_notification_logs")
          .update({ status: "Failed", error_message: errMsg })
          .eq("id", logId);
      }
      return {
        email_sent: false,
        email_error: errMsg,
        notification_id: logId,
      };
    }

    const providerId = resJson?.id ? String(resJson.id) : null;
    if (logId) {
      await params.supabaseAdmin
        .from("email_notification_logs")
        .update({
          status: "Sent",
          provider_message_id: providerId,
          error_message: null,
          sent_at: new Date().toISOString(),
        })
        .eq("id", logId);
    }
    return {
      email_sent: true,
      notification_id: logId,
      provider_message_id: providerId ?? undefined,
    };
  } catch (err) {
    const errMsg = err instanceof Error ? err.message : String(err);
    if (logId) {
      await params.supabaseAdmin
        .from("email_notification_logs")
        .update({ status: "Failed", error_message: errMsg })
        .eq("id", logId);
    }
    return { email_sent: false, email_error: errMsg, notification_id: logId };
  }
}

async function requireAuthenticatedUser(
  req: Request,
  supabaseAdmin: AdminClient
) {
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "").trim();
  if (!token) return null;
  const { data, error } = await supabaseAdmin.auth.getUser(token);
  if (error || !data?.user) return null;
  return data.user;
}

async function isActiveAdmin(
  supabaseAdmin: AdminClient,
  userId: string
): Promise<{ isAdmin: boolean; role: string | null }> {
  const { data } = await supabaseAdmin
    .from("admin_users")
    .select("role, is_active")
    .eq("user_id", userId)
    .eq("is_active", true)
    .maybeSingle();
  return { isAdmin: Boolean(data?.is_active), role: data?.role ?? null };
}

async function notifyAdminForRequestIds(params: {
  supabaseAdmin: AdminClient;
  resendApiKey: string;
  requestIds: string[];
}): Promise<{
  ok: boolean;
  status?: number;
  message?: string;
  email_sent?: boolean;
  email_error?: string;
  duplicate_prevented?: boolean;
  notification_id?: string;
}> {
  const { data: reqRows, error: reqErr } = await params.supabaseAdmin
    .from("mineral_location_access_requests")
    .select(
      "id, user_name, user_email, mobile_number, mineral_key, requested_minerals, location_name, region, request_notes, requested_at, status"
    )
    .in("id", params.requestIds);

  if (reqErr || !reqRows || reqRows.length === 0) {
    return {
      ok: false,
      status: 404,
      message: "No matching 11 Minerals access requests found.",
    };
  }

  const pendingRows = reqRows.filter((r) => r.status === "Pending");
  if (pendingRows.length === 0) {
    return {
      ok: false,
      status: 400,
      message: "Only pending requests can trigger an admin request notification.",
    };
  }

  const first = pendingRows[0];
  const sortedIds = pendingRows.map((r) => String(r.id)).sort().join(",");
  const batchDigest = await sha256Hex(sortedIds);

  const uniqueMinerals = Array.from(
    new Set(
      pendingRows.flatMap((r) =>
        extractRequestMinerals(r as Record<string, unknown>).map(mineralLabel)
      )
    )
  );
  const uniqueLocations = Array.from(
    new Set(
      pendingRows.map((r) =>
        r.region ? `${r.location_name} (${r.region})` : String(r.location_name)
      )
    )
  );

  const adminRecipients = await resolveAdminRecipientEmails(params.supabaseAdmin);
  const tpl = buildMineralRequestAdminEmail({
    requestId: String(first.id),
    customerName: String(first.user_name ?? "Customer"),
    customerEmail: String(first.user_email ?? ""),
    phoneNumber: String(first.mobile_number ?? ""),
    requestedAt: formatDateReadable(first.requested_at),
    mineralsList: uniqueMinerals,
    mineralsSummary: uniqueMinerals.join(", "),
    locationsSummary: uniqueLocations.join(" | "),
    notes: first.request_notes ? String(first.request_notes) : null,
  });

  const emailRes = await sendAndLogEmail({
    supabaseAdmin: params.supabaseAdmin,
    resendApiKey: params.resendApiKey,
    eventType: "MINERAL_REQUEST_ADMIN",
    idempotencyKey: `mineral_req_admin:${batchDigest}`,
    to: adminRecipients,
    subject: tpl.subject,
    html: tpl.html,
    relatedUserId: null,
    relatedRequestId: String(first.id),
  });

  return {
    ok: true,
    ...emailRes,
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ success: false, message: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const resendApiKey = Deno.env.get("RESEND_API_KEY") ?? "";

  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse(
      { success: false, message: "Supabase service environment missing." },
      500
    );
  }

  const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let payload: Record<string, unknown>;
  try {
    payload = await req.json();
  } catch {
    return jsonResponse(
      { success: false, message: "Invalid JSON request body." },
      400
    );
  }

  const action = String(payload.action ?? "").trim();

  // ---------------------------------------------------------------------------
  // 1. Public (No-Login) Guest Submits 11 Minerals Access Request -> Email Admin
  // ---------------------------------------------------------------------------
  if (action === "submit_guest_mineral_request") {
    const fullName = String(payload.full_name ?? "").trim();
    const phoneNumber = String(payload.phone_number ?? "").trim();
    const email = String(payload.email ?? "").trim().toLowerCase();
    const mineralKeys = Array.isArray(payload.mineral_keys)
      ? payload.mineral_keys.map((x) => String(x).trim()).filter(Boolean)
      : null;
    const primaryLocationKey =
      typeof payload.primary_location_key === "string" &&
      payload.primary_location_key.trim()
        ? payload.primary_location_key.trim()
        : null;
    const notes =
      typeof payload.notes === "string" && payload.notes.trim()
        ? payload.notes.trim()
        : null;

    const { data: rpcData, error: rpcErr } = await supabaseAdmin.rpc(
      "submit_guest_mineral_access_request",
      {
        p_full_name: fullName,
        p_phone_number: phoneNumber,
        p_email: email,
        p_mineral_keys: mineralKeys,
        p_primary_location_key: primaryLocationKey,
        p_notes: notes,
      }
    );

    if (rpcErr || !rpcData) {
      return jsonResponse(
        {
          success: false,
          code: "DB_ERROR",
          message: rpcErr?.message ?? "Unable to save access request.",
        },
        500
      );
    }

    const result = rpcData as Record<string, unknown>;
    if (result.success !== true) {
      return jsonResponse(result, 200);
    }

    const createdIds = Array.isArray(result.created_request_ids)
      ? result.created_request_ids.map((x) => String(x).trim()).filter(Boolean)
      : result.request_id
      ? [String(result.request_id)]
      : [];

    let emailRes: Record<string, unknown> = { email_sent: false };
    if (createdIds.length > 0) {
      emailRes = await notifyAdminForRequestIds({
        supabaseAdmin,
        resendApiKey,
        requestIds: createdIds,
      });
    }

    return jsonResponse({
      ...result,
      email_sent: emailRes.email_sent === true,
      email_error: emailRes.email_error,
      notification_id: emailRes.notification_id,
    });
  }

  // ---------------------------------------------------------------------------
  // 2. Public Notify Helper for Newly Submitted Pending Request IDs
  // ---------------------------------------------------------------------------
  if (action === "notify_guest_mineral_request" || action === "notify_mineral_request_submitted") {
    const rawIds = Array.isArray(payload.request_ids)
      ? payload.request_ids.map((x) => String(x).trim()).filter(Boolean)
      : payload.request_id
      ? [String(payload.request_id).trim()]
      : [];
    if (rawIds.length === 0) {
      return jsonResponse(
        { success: false, message: "request_ids array is required." },
        400
      );
    }

    const notifyRes = await notifyAdminForRequestIds({
      supabaseAdmin,
      resendApiKey,
      requestIds: rawIds,
    });
    if (!notifyRes.ok) {
      return jsonResponse(
        { success: false, message: notifyRes.message ?? "Unable to notify admin." },
        notifyRes.status ?? 400
      );
    }

    return jsonResponse({
      success: true,
      email_sent: notifyRes.email_sent === true,
      email_error: notifyRes.email_error,
      duplicate_prevented: notifyRes.duplicate_prevented,
      notification_id: notifyRes.notification_id,
    });
  }

  // All management actions below strictly require an authenticated Admin session
  const caller = await requireAuthenticatedUser(req, supabaseAdmin);
  if (!caller) {
    return jsonResponse(
      { success: false, message: "Unauthorized: valid administrator session required." },
      401
    );
  }

  const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
  if (!adminInfo.isAdmin) {
    return jsonResponse(
      { success: false, message: "Unauthorized: Administrator privileges required." },
      403
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Admin Approves 11 Minerals Access Request -> Generate Passkey + Email
  // ---------------------------------------------------------------------------
  if (action === "admin_approve_mineral_request") {
    const requestId =
      typeof payload.request_id === "string" && payload.request_id.trim()
        ? payload.request_id.trim()
        : Array.isArray(payload.request_ids) && payload.request_ids.length > 0
        ? String(payload.request_ids[0]).trim()
        : "";
    const expiresInDays = Number(payload.expires_in_days ?? 30);
    const customExpiresAt =
      typeof payload.expires_at === "string" && payload.expires_at.trim()
        ? payload.expires_at.trim()
        : null;
    const adminResponse =
      typeof payload.admin_response === "string" && payload.admin_response.trim()
        ? payload.admin_response.trim()
        : "Mineral coordinate access approved. Enter the emailed passkey once to unlock all approved minerals.";
    const forceReissue = payload.force_reissue === true;

    if (!requestId) {
      return jsonResponse(
        { success: false, message: "request_id is required." },
        400
      );
    }

    let expiresAtDate: Date;
    if (customExpiresAt) {
      expiresAtDate = new Date(customExpiresAt);
    } else {
      const days = Number.isFinite(expiresInDays)
        ? Math.min(Math.max(expiresInDays, 1), 3650)
        : 30;
      expiresAtDate = new Date(Date.now() + days * 24 * 60 * 60 * 1000);
    }
    if (Number.isNaN(expiresAtDate.getTime()) || expiresAtDate.getTime() <= Date.now()) {
      return jsonResponse(
        { success: false, message: "Passkey expiry date and time must be in the future." },
        400
      );
    }

    const plainPasskey = generateSecurePasskey();
    const normalizedKey = plainPasskey.toUpperCase().trim();
    const passkeyHash = await sha256Hex(`alamri_mineral_pk_v1:${normalizedKey}`);
    const passkeyHint = `••••-${normalizedKey.slice(-4)}`;

    const { data: approveData, error: approveErr } = await supabaseAdmin.rpc(
      "admin_approve_combined_location_request",
      {
        p_request_id: requestId,
        p_passkey_hash: passkeyHash,
        p_passkey_hint: passkeyHint,
        p_expires_at: expiresAtDate.toISOString(),
        p_admin_id: caller.id,
        p_admin_response: adminResponse,
        p_force_reissue: forceReissue,
      }
    );

    if (approveErr || !approveData) {
      return jsonResponse(
        {
          success: false,
          message: approveErr?.message ?? "Failed to approve mineral access request.",
        },
        500
      );
    }

    const approveResult = approveData as Record<string, unknown>;
    if (approveResult.success !== true) {
      return jsonResponse(approveResult, 400);
    }

    if (approveResult.already_approved === true) {
      return jsonResponse({
        success: true,
        already_approved: true,
        duplicate_prevented: true,
        email_sent: true,
        passkey_hint: approveResult.passkey_hint,
        expires_at: approveResult.expires_at,
        message:
          String(
            approveResult.message ??
              "Request is already approved with an active passkey. Duplicate email prevented."
          ),
      });
    }

    const customerEmail = String(approveResult.customer_email ?? "").trim();
    const customerName = String(approveResult.customer_name ?? "Customer").trim();
    const approvedKeys = Array.isArray(approveResult.requested_minerals)
      ? approveResult.requested_minerals.map((x) => String(x).trim()).filter(Boolean)
      : [];
    const approvedMineralsLabels = approvedKeys.map(mineralLabel);
    const mineralsSummary = approvedMineralsLabels.join(", ");
    const locName = String(approveResult.location_name ?? "").trim();
    const locRegion = String(approveResult.region ?? "").trim();
    const locationsSummary = locRegion ? `${locName} (${locRegion})` : locName;
    const passkeyId = String(approveResult.passkey_id ?? "");

    const tpl = buildMineralApprovedPasskeyEmail({
      customerName,
      requestId,
      approvedMinerals: approvedMineralsLabels,
      mineralsSummary,
      locationsSummary,
      passkey: plainPasskey,
      expiresAt: formatDateReadable(String(approveResult.expires_at ?? expiresAtDate.toISOString())),
      adminNote: adminResponse,
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: "MINERAL_REQUEST_APPROVED_PASSKEY",
      idempotencyKey: `mineral_approved_pk:${passkeyId}`,
      to: [customerEmail],
      subject: tpl.subject,
      html: tpl.html,
      text: tpl.text,
      relatedUserId: approveResult.customer_id ? String(approveResult.customer_id) : null,
      relatedRequestId: requestId,
    });

    // NEVER return plainPasskey or passkeyHash in API response!
    return jsonResponse({
      success: true,
      approved_count: approvedKeys.length || 1,
      requested_minerals: approvedKeys,
      passkey_hint: String(approveResult.passkey_hint ?? passkeyHint),
      expires_at: String(approveResult.expires_at ?? expiresAtDate.toISOString()),
      ...emailRes,
    });
  }

  // ---------------------------------------------------------------------------
  // 4. Admin Rejects or Revokes 11 Minerals Request -> Revoke Passkey + Email
  // ---------------------------------------------------------------------------
  if (action === "admin_reject_or_revoke_mineral_request") {
    const requestId = String(payload.request_id ?? "").trim();
    const reviewAction = String(payload.review_action ?? "").trim(); // 'Reject' | 'Revoke'
    const adminResponse =
      typeof payload.admin_response === "string" && payload.admin_response.trim()
        ? payload.admin_response.trim()
        : null;

    if (!requestId || !["Reject", "Revoke"].includes(reviewAction)) {
      return jsonResponse(
        { success: false, message: "request_id and review_action (Reject/Revoke) required." },
        400
      );
    }

    const { data: reqRow } = await supabaseAdmin
      .from("mineral_location_access_requests")
      .select("*")
      .eq("id", requestId)
      .maybeSingle();

    if (!reqRow) {
      return jsonResponse({ success: false, message: "Request not found." }, 404);
    }
    if (reqRow.user_id && reqRow.user_id === caller.id) {
      return jsonResponse(
        { success: false, message: "Admins cannot reject or revoke their own requests." },
        400
      );
    }

    const newStatus = reviewAction === "Revoke" ? "Revoked" : "Rejected";
    if (reqRow.status === newStatus) {
      return jsonResponse({
        success: true,
        already_processed: true,
        duplicate_prevented: true,
        email_sent: true,
        message: `Request is already ${newStatus}. Duplicate email prevented.`,
      });
    }

    const nowIso = new Date().toISOString();

    if (reqRow.passkey_id) {
      await supabaseAdmin
        .from("mineral_passkeys")
        .update({
          status: "Revoked",
          revoked_at: nowIso,
          revoked_by: caller.id,
          revoke_reason: adminResponse ?? `Access ${newStatus.toLowerCase()} by administrator`,
        })
        .eq("id", reqRow.passkey_id)
        .eq("status", "Active");

      await supabaseAdmin
        .from("mineral_access_sessions")
        .update({ revoked_at: nowIso })
        .eq("passkey_id", reqRow.passkey_id)
        .is("revoked_at", null);
    }

    await supabaseAdmin
      .from("mineral_location_access_requests")
      .update({
        status: newStatus,
        reviewed_at: nowIso,
        reviewed_by: caller.id,
        admin_response: adminResponse,
        passkey_verified_at: null,
      })
      .eq("id", requestId);

    const reqMinerals = extractRequestMinerals(reqRow as Record<string, unknown>);
    const reqMineralsLabels = reqMinerals.map(mineralLabel);

    await supabaseAdmin.from("mineral_location_access_logs").insert({
      request_id: reqRow.id,
      user_id: reqRow.user_id ?? null,
      user_name: reqRow.user_name,
      user_email: reqRow.user_email,
      mineral_key:
        reqMinerals.length === 1
          ? reqMinerals[0]
          : reqMinerals.join(", "),
      location_key: reqRow.location_key,
      action: newStatus === "Revoked" ? "REVOKED" : "REJECTED",
      actor_id: caller.id,
      details: {
        admin_response: adminResponse,
        requested_minerals: reqMinerals,
      },
    });

    const tpl = buildMineralRejectedOrRevokedEmail({
      customerName: reqRow.user_name,
      requestId: String(reqRow.id),
      action: newStatus as "Rejected" | "Revoked",
      mineralsList: reqMineralsLabels,
      mineralsSummary: reqMineralsLabels.join(", "),
      locationsSummary: reqRow.region
        ? `${reqRow.location_name} (${reqRow.region})`
        : String(reqRow.location_name),
      reason: adminResponse,
      reviewedAt: formatDateReadable(nowIso),
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType:
        newStatus === "Revoked"
          ? "MINERAL_REQUEST_REVOKED"
          : "MINERAL_REQUEST_REJECTED",
      idempotencyKey: `mineral_${newStatus.toLowerCase()}:${reqRow.id}:${nowIso.slice(0, 19)}`,
      to: [reqRow.user_email],
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: reqRow.user_id ?? null,
      relatedRequestId: reqRow.id,
    });

    return jsonResponse({
      success: true,
      status: newStatus,
      ...emailRes,
    });
  }

  return jsonResponse(
    { success: false, message: `Unsupported action: ${action}` },
    400
  );
});
