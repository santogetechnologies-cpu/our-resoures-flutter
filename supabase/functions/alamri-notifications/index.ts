import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.8";
import {
  buildCustomerApprovedEmail,
  buildCustomerDeletedEmail,
  buildCustomerRegisteredAdminEmail,
  buildCustomerRejectedEmail,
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
  Gold: "الذهب (Gold)",
  Limestone: "الحجر الجيري (Limestone)",
  Zinc: "الزنك (Zinc)",
  Copper: "النحاس (Copper)",
  Marble: "الرخام (Marble)",
  Bauxite: "البوكسيت (Bauxite)",
  Phosphate: "الفوسفات (Phosphate)",
  Sandstone: "الحجر الرملي (Sandstone)",
  SilicaSand: "رمل السيليكا (Silica Sand)",
  Aluminium: "الألومنيوم (Aluminum)",
  Uranium: "اليورانيوم (Uranium)",
};

function mineralLabel(key: string): string {
  return MINERAL_LABELS[key] ?? key;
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

  // Always include the platform official admin inbox if configured/present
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
    new Set(params.to.map((e) => e.trim()).filter((e) => e.includes("@")))
  );
  if (cleanTo.length === 0) {
    return {
      email_sent: false,
      email_error: "No valid recipient email address found.",
    };
  }

  const recipientDisplay = cleanTo.join(", ");

  // Idempotency guard against duplicate notifications
  const { data: existingLog } = await params.supabaseAdmin
    .from("email_notification_logs")
    .select("id, status, provider_message_id, attempts")
    .eq("idempotency_key", params.idempotencyKey)
    .maybeSingle();

  if (existingLog?.status === "Sent") {
    return {
      email_sent: true,
      duplicate_prevented: true,
      notification_id: existingLog.id,
      provider_message_id: existingLog.provider_message_id ?? undefined,
    };
  }

  let logId = existingLog?.id as string | undefined;
  if (!logId) {
    const { data: inserted, error: insertErr } = await params.supabaseAdmin
      .from("email_notification_logs")
      .insert({
        event_type: params.eventType,
        idempotency_key: params.idempotencyKey,
        recipient_email: recipientDisplay,
        subject: params.subject,
        related_user_id: params.relatedUserId ?? null,
        related_request_id: params.relatedRequestId ?? null,
        status: "Pending",
        attempts: 1,
      })
      .select("id")
      .single();

    if (insertErr) {
      // Handle race condition on unique idempotency_key
      const { data: raced } = await params.supabaseAdmin
        .from("email_notification_logs")
        .select("id, status")
        .eq("idempotency_key", params.idempotencyKey)
        .maybeSingle();
      if (raced?.status === "Sent") {
        return {
          email_sent: true,
          duplicate_prevented: true,
          notification_id: raced.id,
        };
      }
      logId = raced?.id;
    } else {
      logId = inserted?.id;
    }
  } else if (params.forceRetry || existingLog.status === "Failed") {
    await params.supabaseAdmin
      .from("email_notification_logs")
      .update({
        status: "Pending",
        attempts: (existingLog.attempts ?? 1) + 1,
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

  const caller = await requireAuthenticatedUser(req, supabaseAdmin);
  if (!caller) {
    return jsonResponse(
      { success: false, message: "Unauthorized: valid user session required." },
      401
    );
  }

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
  // 1. New Customer Registration -> Notify Admin
  // ---------------------------------------------------------------------------
  if (action === "notify_customer_registered") {
    const targetUserId = String(payload.user_id ?? caller.id).trim();
    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (targetUserId !== caller.id && !adminInfo.isAdmin) {
      return jsonResponse({ success: false, message: "Forbidden." }, 403);
    }

    const { data: profile } = await supabaseAdmin
      .from("customer_profiles")
      .select("user_id, email, full_name, mobile_number, created_at, approval_status")
      .eq("user_id", targetUserId)
      .maybeSingle();

    if (!profile) {
      return jsonResponse(
        { success: false, message: "Customer profile not found." },
        404
      );
    }

    const adminRecipients = await resolveAdminRecipientEmails(supabaseAdmin);
    const tpl = buildCustomerRegisteredAdminEmail({
      fullName: profile.full_name || profile.email,
      email: profile.email,
      mobileNumber: profile.mobile_number || "",
      registeredAt: formatDateReadable(profile.created_at),
      userId: profile.user_id,
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: "CUSTOMER_REGISTERED_ADMIN",
      idempotencyKey: `cust_reg_admin:${profile.user_id}`,
      to: adminRecipients,
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: profile.user_id,
    });

    return jsonResponse({
      success: true,
      ...emailRes,
    });
  }

  // ---------------------------------------------------------------------------
  // 2. Admin Reviews Customer Registration (APPROVE / REJECT)
  // ---------------------------------------------------------------------------
  if (action === "admin_review_customer_registration") {
    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (!adminInfo.isAdmin) {
      return jsonResponse(
        { success: false, message: "Unauthorized: Administrator privileges required." },
        403
      );
    }

    const targetUserId = String(payload.target_user_id ?? "").trim();
    const decision = String(payload.decision ?? "").trim().toUpperCase();
    const rejectionReason =
      typeof payload.rejection_reason === "string"
        ? payload.rejection_reason.trim()
        : null;

    if (!targetUserId || !["APPROVE", "REJECT"].includes(decision)) {
      return jsonResponse(
        { success: false, message: "target_user_id and valid decision (APPROVE/REJECT) required." },
        400
      );
    }
    if (decision === "REJECT" && targetUserId === caller.id) {
      return jsonResponse(
        { success: false, message: "You cannot reject your own administrator account." },
        400
      );
    }

    const { data: userRes } = await supabaseAdmin.auth.admin.getUserById(targetUserId);
    const targetAuthUser = userRes?.user;
    if (!targetAuthUser) {
      return jsonResponse({ success: false, message: "Customer account not found." }, 404);
    }

    const { data: existingProfile } = await supabaseAdmin
      .from("customer_profiles")
      .select("*")
      .eq("user_id", targetUserId)
      .maybeSingle();

    const targetStatus = decision === "APPROVE" ? "Approved" : "Rejected";
    if (existingProfile?.approval_status === targetStatus) {
      return jsonResponse({
        success: true,
        already_processed: true,
        duplicate_prevented: true,
        approval_status: targetStatus,
        email_sent: true,
        message: `Customer registration is already ${targetStatus}. Duplicate notification prevented.`,
      });
    }

    const nowIso = new Date().toISOString();
    const fullName =
      existingProfile?.full_name ||
      String(targetAuthUser.user_metadata?.full_name ?? "").trim() ||
      (targetAuthUser.email ?? "").split("@")[0] ||
      "Customer";
    const mobile =
      existingProfile?.mobile_number ||
      String(targetAuthUser.user_metadata?.mobile_number ?? "").trim();
    const customerEmail = (targetAuthUser.email ?? existingProfile?.email ?? "").trim();

    if (decision === "APPROVE") {
      await supabaseAdmin.auth.admin.updateUserById(targetUserId, {
        email_confirm: true,
      });
    }

    const { error: upsertErr } = await supabaseAdmin
      .from("customer_profiles")
      .upsert({
        user_id: targetUserId,
        email: customerEmail,
        full_name: fullName,
        mobile_number: mobile,
        approval_status: targetStatus,
        rejection_reason: decision === "REJECT" ? rejectionReason || null : null,
        approved_at: decision === "APPROVE" ? nowIso : existingProfile?.approved_at ?? null,
        approved_by: decision === "APPROVE" ? caller.id : existingProfile?.approved_by ?? null,
        rejected_at: decision === "REJECT" ? nowIso : existingProfile?.rejected_at ?? null,
        rejected_by: decision === "REJECT" ? caller.id : existingProfile?.rejected_by ?? null,
      });

    if (upsertErr) {
      return jsonResponse(
        { success: false, message: `Database error: ${upsertErr.message}` },
        500
      );
    }

    await supabaseAdmin.from("admin_user_management_logs").insert({
      actor_id: caller.id,
      target_user_id: targetUserId,
      target_email: customerEmail,
      action: decision === "APPROVE" ? "APPROVE_REGISTRATION" : "REJECT_REGISTRATION",
      details: { reason: rejectionReason },
    });

    const tpl =
      decision === "APPROVE"
        ? buildCustomerApprovedEmail({
            fullName,
            email: customerEmail,
            approvedAt: formatDateReadable(nowIso),
          })
        : buildCustomerRejectedEmail({
            fullName,
            email: customerEmail,
            rejectionReason,
            rejectedAt: formatDateReadable(nowIso),
          });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: decision === "APPROVE" ? "CUSTOMER_APPROVED" : "CUSTOMER_REJECTED",
      idempotencyKey: `cust_review:${targetUserId}:${targetStatus}:${nowIso.slice(0, 19)}`,
      to: [customerEmail],
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: targetUserId,
    });

    return jsonResponse({
      success: true,
      approval_status: targetStatus,
      ...emailRes,
      message: `Customer registration ${targetStatus.toLowerCase()}.`,
    });
  }

  // ---------------------------------------------------------------------------
  // 3. Customer Submits 11 Minerals Access Request -> Notify Admin
  // ---------------------------------------------------------------------------
  if (action === "notify_mineral_request_submitted") {
    const rawIds = Array.isArray(payload.request_ids)
      ? payload.request_ids.map((x) => String(x).trim()).filter(Boolean)
      : [];
    if (rawIds.length === 0) {
      return jsonResponse(
        { success: false, message: "request_ids array is required." },
        400
      );
    }

    const { data: reqRows, error: reqErr } = await supabaseAdmin
      .from("mineral_location_access_requests")
      .select(
        "id, user_id, user_name, user_email, mobile_number, mineral_key, location_name, region, request_notes, requested_at"
      )
      .in("id", rawIds);

    if (reqErr || !reqRows || reqRows.length === 0) {
      return jsonResponse(
        { success: false, message: "No matching location access requests found." },
        404
      );
    }

    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (!adminInfo.isAdmin && reqRows.some((r) => r.user_id !== caller.id)) {
      return jsonResponse({ success: false, message: "Forbidden." }, 403);
    }

    const first = reqRows[0];
    const sortedIds = reqRows.map((r) => String(r.id)).sort().join(",");
    const batchDigest = await sha256Hex(sortedIds);

    const uniqueMinerals = Array.from(
      new Set(reqRows.map((r) => mineralLabel(String(r.mineral_key))))
    );
    const uniqueLocations = Array.from(
      new Set(
        reqRows.map((r) =>
          r.region ? `${r.location_name} (${r.region})` : String(r.location_name)
        )
      )
    );

    const adminRecipients = await resolveAdminRecipientEmails(supabaseAdmin);
    const tpl = buildMineralRequestAdminEmail({
      customerName: first.user_name,
      customerEmail: first.user_email,
      customerId: first.user_id,
      mobileNumber: first.mobile_number ?? "",
      requestedAt: formatDateReadable(first.requested_at),
      mineralsSummary: uniqueMinerals.join(", "),
      locationsSummary: uniqueLocations.join(" | "),
      notes: first.request_notes,
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: "MINERAL_REQUEST_ADMIN",
      idempotencyKey: `mineral_req_admin:${batchDigest}`,
      to: adminRecipients,
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: first.user_id,
      relatedRequestId: first.id,
    });

    return jsonResponse({
      success: true,
      ...emailRes,
    });
  }

  // ---------------------------------------------------------------------------
  // 4. Admin Approves 11 Minerals Access Request -> Generate Passkey + Email
  // ---------------------------------------------------------------------------
  if (action === "admin_approve_mineral_request") {
    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (!adminInfo.isAdmin) {
      return jsonResponse(
        { success: false, message: "Unauthorized: Administrator privileges required." },
        403
      );
    }

    const rawIds = Array.isArray(payload.request_ids)
      ? payload.request_ids.map((x) => String(x).trim()).filter(Boolean)
      : payload.request_id
      ? [String(payload.request_id).trim()]
      : [];
    const expiresInDays = Number(payload.expires_in_days ?? 30);
    const customExpiresAt =
      typeof payload.expires_at === "string" && payload.expires_at.trim()
        ? payload.expires_at.trim()
        : null;
    const adminResponse =
      typeof payload.admin_response === "string" && payload.admin_response.trim()
        ? payload.admin_response.trim()
        : "11 Minerals access approved. Use the emailed passkey to unlock protected coordinates.";
    const forceReissue = payload.force_reissue === true;

    if (rawIds.length === 0) {
      return jsonResponse(
        { success: false, message: "request_id or request_ids is required." },
        400
      );
    }

    let expiresAtDate: Date;
    if (customExpiresAt) {
      expiresAtDate = new Date(customExpiresAt);
    } else {
      const days = Number.isFinite(expiresInDays) ? Math.min(Math.max(expiresInDays, 1), 3650) : 30;
      expiresAtDate = new Date(Date.now() + days * 24 * 60 * 60 * 1000);
    }
    if (Number.isNaN(expiresAtDate.getTime()) || expiresAtDate.getTime() <= Date.now()) {
      return jsonResponse(
        { success: false, message: "Passkey expiry date and time must be in the future." },
        400
      );
    }

    const { data: reqRows, error: reqErr } = await supabaseAdmin
      .from("mineral_location_access_requests")
      .select("*")
      .in("id", rawIds);

    if (reqErr || !reqRows || reqRows.length === 0) {
      return jsonResponse(
        { success: false, message: "Location access request(s) not found." },
        404
      );
    }

    // Prevent approving requests from multiple different customers in one passkey
    const distinctUsers = Array.from(new Set(reqRows.map((r) => String(r.user_id))));
    if (distinctUsers.length !== 1) {
      return jsonResponse(
        { success: false, message: "Batch approval must belong to a single customer." },
        400
      );
    }
    const targetUserId = distinctUsers[0];
    if (targetUserId === caller.id) {
      return jsonResponse(
        { success: false, message: "Users cannot approve or revoke their own requests." },
        400
      );
    }

    // Duplicate approval guard: avoid re-issuing & sending duplicate approval email
    const pendingOrEligible = forceReissue
      ? reqRows
      : reqRows.filter((r) => r.status !== "Approved" || !r.passkey_id);

    if (pendingOrEligible.length === 0) {
      return jsonResponse({
        success: true,
        already_approved: true,
        duplicate_prevented: true,
        email_sent: true,
        message:
          "Request(s) are already approved with an active passkey. Duplicate email prevented.",
      });
    }

    const targetIds = pendingOrEligible.map((r) => String(r.id));
    const first = pendingOrEligible[0];
    const customerEmail = String(first.user_email ?? "").trim();
    const customerName = String(first.user_name ?? "Customer").trim();
    const nowIso = new Date().toISOString();

    // Ensure customer account itself is marked Approved if admin approves their request
    const { data: cpRow } = await supabaseAdmin
      .from("customer_profiles")
      .select("approval_status")
      .eq("user_id", targetUserId)
      .maybeSingle();

    if (cpRow && cpRow.approval_status === "Rejected") {
      return jsonResponse(
        {
          success: false,
          message: "Cannot approve mineral access for a rejected customer account.",
        },
        400
      );
    }

    // Generate cryptographic random passkey & SHA-256 hash (matching PostgreSQL pgcrypto)
    const plainPasskey = generateSecurePasskey();
    const normalizedKey = plainPasskey.toUpperCase().trim();
    const passkeyHash = await sha256Hex(`alamri_mineral_pk_v1:${normalizedKey}`);
    const passkeyHint = `••••-${normalizedKey.slice(-4)}`;

    // Revoke any previous active passkey linked to these requests
    const prevPasskeyIds = pendingOrEligible
      .map((r) => r.passkey_id)
      .filter((id): id is string => Boolean(id));
    if (prevPasskeyIds.length > 0) {
      await supabaseAdmin
        .from("mineral_passkeys")
        .update({
          status: "Revoked",
          revoked_at: nowIso,
          revoked_by: caller.id,
          revoke_reason: "Superseded by newly issued passkey",
        })
        .in("id", prevPasskeyIds)
        .eq("status", "Active");
    }

    const uniqueMineralKeys = Array.from(
      new Set(pendingOrEligible.map((r) => String(r.mineral_key)))
    );

    const { data: insertedPk, error: pkErr } = await supabaseAdmin
      .from("mineral_passkeys")
      .insert({
        request_id: null,
        location_request_id: first.id,
        user_id: targetUserId,
        mineral_key: uniqueMineralKeys[0],
        customer_email: customerEmail,
        passkey_hash: passkeyHash,
        passkey_hint: passkeyHint,
        status: "Active",
        issued_by: caller.id,
        issued_at: nowIso,
        expires_at: expiresAtDate.toISOString(),
      })
      .select("id, passkey_hint, expires_at")
      .single();

    if (pkErr || !insertedPk) {
      return jsonResponse(
        { success: false, message: `Failed to store passkey: ${pkErr?.message}` },
        500
      );
    }

    await supabaseAdmin.from("mineral_passkey_minerals").insert(
      uniqueMineralKeys.map((mk) => ({
        passkey_id: insertedPk.id,
        mineral_key: mk,
      }))
    );

    const { error: updErr } = await supabaseAdmin
      .from("mineral_location_access_requests")
      .update({
        status: "Approved",
        reviewed_at: nowIso,
        reviewed_by: caller.id,
        admin_response: adminResponse,
        requires_passkey: true,
        passkey_id: insertedPk.id,
        passkey_verified_at: null,
      })
      .in("id", targetIds);

    if (updErr) {
      return jsonResponse(
        { success: false, message: `Failed to update request status: ${updErr.message}` },
        500
      );
    }

    // Write comprehensive audit logs
    const logRows = pendingOrEligible.flatMap((r) => [
      {
        request_id: r.id,
        user_id: r.user_id,
        user_name: r.user_name,
        user_email: r.user_email,
        mineral_key: r.mineral_key,
        location_key: r.location_key,
        action: "APPROVED",
        actor_id: caller.id,
        details: {
          admin_response: adminResponse,
          passkey_id: insertedPk.id,
          passkey_hint: passkeyHint,
          expires_at: expiresAtDate.toISOString(),
        },
      },
      {
        request_id: r.id,
        user_id: r.user_id,
        user_name: r.user_name,
        user_email: r.user_email,
        mineral_key: r.mineral_key,
        location_key: r.location_key,
        action: "PASSKEY_GENERATED",
        actor_id: caller.id,
        details: {
          passkey_id: insertedPk.id,
          passkey_hint: passkeyHint,
          expires_at: expiresAtDate.toISOString(),
        },
      },
    ]);
    await supabaseAdmin.from("mineral_location_access_logs").insert(logRows);

    const mineralsSummary = uniqueMineralKeys.map(mineralLabel).join(", ");
    const locationsSummary = Array.from(
      new Set(
        pendingOrEligible.map((r) =>
          r.region ? `${r.location_name} (${r.region})` : String(r.location_name)
        )
      )
    ).join(" | ");

    const tpl = buildMineralApprovedPasskeyEmail({
      customerName,
      mineralsSummary,
      locationsSummary,
      passkey: plainPasskey,
      expiresAt: formatDateReadable(expiresAtDate),
      adminNote: adminResponse,
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: "MINERAL_REQUEST_APPROVED_PASSKEY",
      idempotencyKey: `mineral_approved_pk:${insertedPk.id}`,
      to: [customerEmail],
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: targetUserId,
      relatedRequestId: first.id,
    });

    // NEVER return plainPasskey or passkeyHash in API response!
    return jsonResponse({
      success: true,
      approved_count: targetIds.length,
      passkey_hint: insertedPk.passkey_hint,
      expires_at: insertedPk.expires_at,
      ...emailRes,
    });
  }

  // ---------------------------------------------------------------------------
  // 5. Admin Rejects or Revokes 11 Minerals Request -> Revoke Passkey + Email
  // ---------------------------------------------------------------------------
  if (action === "admin_reject_or_revoke_mineral_request") {
    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (!adminInfo.isAdmin) {
      return jsonResponse(
        { success: false, message: "Unauthorized: Administrator privileges required." },
        403
      );
    }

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
    if (reqRow.user_id === caller.id) {
      return jsonResponse(
        { success: false, message: "Users cannot reject or revoke their own requests." },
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

    await supabaseAdmin.from("mineral_location_access_logs").insert({
      request_id: reqRow.id,
      user_id: reqRow.user_id,
      user_name: reqRow.user_name,
      user_email: reqRow.user_email,
      mineral_key: reqRow.mineral_key,
      location_key: reqRow.location_key,
      action: newStatus === "Revoked" ? "REVOKED" : "REJECTED",
      actor_id: caller.id,
      details: { admin_response: adminResponse },
    });

    const tpl = buildMineralRejectedOrRevokedEmail({
      customerName: reqRow.user_name,
      action: newStatus as "Rejected" | "Revoked",
      mineralsSummary: mineralLabel(String(reqRow.mineral_key)),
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
      relatedUserId: reqRow.user_id,
      relatedRequestId: reqRow.id,
    });

    return jsonResponse({
      success: true,
      status: newStatus,
      ...emailRes,
    });
  }

  // ---------------------------------------------------------------------------
  // 6. Admin Deletes Customer Account -> Email Customer
  // ---------------------------------------------------------------------------
  if (action === "admin_delete_customer_account") {
    const adminInfo = await isActiveAdmin(supabaseAdmin, caller.id);
    if (!adminInfo.isAdmin) {
      return jsonResponse(
        { success: false, message: "Unauthorized: Administrator privileges required." },
        403
      );
    }

    const targetUserId = String(payload.target_user_id ?? "").trim();
    const reason =
      typeof payload.reason === "string" && payload.reason.trim()
        ? payload.reason.trim()
        : null;

    if (!targetUserId) {
      return jsonResponse(
        { success: false, message: "target_user_id is required." },
        400
      );
    }
    if (targetUserId === caller.id) {
      return jsonResponse(
        { success: false, message: "You cannot delete your own administrator account." },
        400
      );
    }

    const targetAdmin = await isActiveAdmin(supabaseAdmin, targetUserId);
    if (targetAdmin.isAdmin) {
      return jsonResponse(
        {
          success: false,
          message: "Revoke administrator privileges before deleting this user.",
        },
        400
      );
    }

    const { data: userRes } = await supabaseAdmin.auth.admin.getUserById(targetUserId);
    const targetAuthUser = userRes?.user;
    if (!targetAuthUser) {
      return jsonResponse({ success: false, message: "Customer account not found." }, 404);
    }

    const { data: existingProfile } = await supabaseAdmin
      .from("customer_profiles")
      .select("full_name, email")
      .eq("user_id", targetUserId)
      .maybeSingle();

    const customerEmail = (targetAuthUser.email ?? existingProfile?.email ?? "").trim();
    const fullName =
      existingProfile?.full_name ||
      String(targetAuthUser.user_metadata?.full_name ?? "").trim() ||
      customerEmail.split("@")[0] ||
      "Customer";
    const nowIso = new Date().toISOString();

    const { error: delErr } = await supabaseAdmin.auth.admin.deleteUser(targetUserId, false);
    if (delErr) {
      return jsonResponse(
        { success: false, message: `Failed to delete user: ${delErr.message}` },
        500
      );
    }

    await supabaseAdmin.from("admin_user_management_logs").insert({
      actor_id: caller.id,
      target_user_id: targetUserId,
      target_email: customerEmail,
      action: "DELETE_USER",
      details: { reason, full_name: fullName },
    });

    const tpl = buildCustomerDeletedEmail({
      fullName,
      email: customerEmail,
      deletedAt: formatDateReadable(nowIso),
      reason,
    });

    const emailRes = await sendAndLogEmail({
      supabaseAdmin,
      resendApiKey,
      eventType: "CUSTOMER_DELETED",
      idempotencyKey: `cust_deleted:${targetUserId}:${nowIso.slice(0, 19)}`,
      to: [customerEmail],
      subject: tpl.subject,
      html: tpl.html,
      relatedUserId: null,
    });

    return jsonResponse({
      success: true,
      deleted_email: customerEmail,
      ...emailRes,
      message: `Deleted user ${customerEmail}.`,
    });
  }

  return jsonResponse(
    { success: false, message: `Unsupported action: ${action}` },
    400
  );
});
