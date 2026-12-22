// Responsive HTML Email Templates for Al-Amri Geo Platform (Resend)
// Clean white/cream background, bronze/gold corporate identity, responsive layout.

export const PLATFORM_URL = "https://webapp.alamrigeo.com";
export const ADMIN_URL = "https://webapp.alamrigeo.com/admin";
export const SUPPORT_EMAIL = "support@alamrigeo.com";

function esc(value: string | null | undefined): string {
  return (value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function wrapEmailLayout(params: {
  preheader: string;
  badgeText: string;
  badgeColor: string;
  badgeBg: string;
  badgeBorder: string;
  title: string;
  subtitle: string;
  bodyHtml: string;
  ctaLabel?: string;
  ctaUrl?: string;
}): string {
  const ctaBlock =
    params.ctaLabel && params.ctaUrl
      ? `
      <tr>
        <td style="padding: 8px 32px 28px 32px; text-align: center;">
          <a href="${esc(params.ctaUrl)}"
             target="_blank"
             style="display: inline-block; background-color: #7F4D2C; color: #FFFFFF; text-decoration: none; font-weight: 700; font-size: 14px; padding: 13px 28px; border-radius: 10px; border: 1px solid #633B20;">
            ${esc(params.ctaLabel)}
          </a>
        </td>
      </tr>`
      : "";

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${esc(params.title)}</title>
</head>
<body style="margin:0; padding:0; background-color:#F6F3EE; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Arial, sans-serif; color:#1F1916;">
  <div style="display:none; max-height:0; overflow:hidden; opacity:0;">${esc(params.preheader)}</div>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background-color:#F6F3EE; padding: 28px 14px;">
    <tr>
      <td align="center">
        <table role="presentation" width="600" cellspacing="0" cellpadding="0" border="0" style="max-width:600px; width:100%; background-color:#FFFFFF; border-radius:16px; border:1px solid #E5DBCA; overflow:hidden;">
          <!-- Corporate Brand Header -->
          <tr>
            <td style="background: linear-gradient(135deg, #2D1A10 0%, #7F4D2C 100%); background-color:#5D361D; padding: 24px 32px;">
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
                <tr>
                  <td>
                    <div style="font-size:11px; letter-spacing:1.4px; text-transform:uppercase; color:#F3D5A5; font-weight:700;">
                      AL-AMRI GEO PLATFORM
                    </div>
                    <div style="font-size:20px; font-weight:700; color:#FFFFFF; margin-top:4px;">
                      ثرواتنا من أرضنا &bull; Mineral &amp; Geospatial Portal
                    </div>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
          <!-- Status & Headline -->
          <tr>
            <td style="padding: 28px 32px 12px 32px;">
              <span style="display:inline-block; background-color:${params.badgeBg}; color:${params.badgeColor}; border:1px solid ${params.badgeBorder}; border-radius:999px; padding:5px 14px; font-size:12px; font-weight:700;">
                ${esc(params.badgeText)}
              </span>
              <h1 style="margin:14px 0 6px 0; font-size:22px; line-height:1.3; color:#1F1916;">
                ${esc(params.title)}
              </h1>
              <p style="margin:0; font-size:14px; line-height:1.55; color:#63584F;">
                ${esc(params.subtitle)}
              </p>
            </td>
          </tr>
          <!-- Main Body -->
          <tr>
            <td style="padding: 12px 32px 24px 32px; font-size:14px; line-height:1.6; color:#2D241C;">
              ${params.bodyHtml}
            </td>
          </tr>
          ${ctaBlock}
          <!-- Footer -->
          <tr>
            <td style="background-color:#FAF7F2; border-top:1px solid #E7DFD3; padding: 18px 32px; font-size:12px; line-height:1.6; color:#8E8276; text-align:center;">
              <strong style="color:#5D361D;">AL-AMRI GEO PLATFORM</strong> &bull; Mineral &amp; Geospatial Administration Team<br/>
              Portal: <a href="${PLATFORM_URL}" style="color:#7F4D2C; text-decoration:none; font-weight:600;">${PLATFORM_URL}</a>
              &bull; Support: <a href="mailto:${SUPPORT_EMAIL}" style="color:#7F4D2C; text-decoration:none; font-weight:600;">${SUPPORT_EMAIL}</a><br/>
              Automated security notification — please keep your unique passkey confidential.
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

function detailsTable(rows: Array<{ label: string; value: string }>): string {
  const trs = rows
    .map(
      (r) => `
      <tr>
        <td style="padding:9px 12px; border-bottom:1px solid #EFE8DC; font-size:13px; color:#63584F; font-weight:600; width:38%; vertical-align:top;">
          ${esc(r.label)}
        </td>
        <td style="padding:9px 12px; border-bottom:1px solid #EFE8DC; font-size:13px; color:#1F1916; font-weight:600; vertical-align:top; word-break:break-word;">
          ${esc(r.value)}
        </td>
      </tr>`
    )
    .join("");
  return `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background-color:#FAF7F2; border:1px solid #E7DFD3; border-radius:10px; border-collapse:collapse; margin-top:12px;">
    ${trs}
  </table>`;
}

function renderMineralsListHtml(minerals: string[], heading: string): string {
  const items = minerals
    .map(
      (m) => `
      <tr>
        <td style="padding:7px 12px; border-bottom:1px solid #EFE8DC; font-size:13.5px; color:#2D1A10; font-weight:600;">
          <span style="display:inline-block; width:8px; height:8px; border-radius:50%; background-color:#C59965; margin-right:10px; vertical-align:middle;"></span>
          ${esc(m)}
        </td>
      </tr>`
    )
    .join("");

  return `
  <div style="margin:14px 0; background-color:#FAF7F2; border:1px solid #E5DBCA; border-radius:12px; overflow:hidden;">
    <div style="padding:10px 14px; background-color:#F3E9D8; border-bottom:1px solid #E5DBCA; font-size:12.5px; font-weight:700; color:#5D361D; letter-spacing:0.3px;">
      ${esc(heading)} (${minerals.length})
    </div>
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="border-collapse:collapse;">
      ${items}
    </table>
  </div>`;
}

// Email 1: New Combined Mineral Access Request -> Admin
export function buildMineralRequestAdminEmail(input: {
  requestId: string;
  customerName: string;
  customerEmail: string;
  phoneNumber: string;
  requestedAt: string;
  mineralsList: string[];
  mineralsSummary: string;
  locationsSummary: string;
  notes?: string | null;
}): { subject: string; html: string } {
  const reviewUrl = `${ADMIN_URL}?section=requests&requestId=${encodeURIComponent(input.requestId)}`;
  return {
    subject: `New Mineral Access Request (${input.mineralsList.length}): ${input.customerName} — AL-AMRI GEO PLATFORM`,
    html: wrapEmailLayout({
      preheader: `${input.customerName} (${input.customerEmail}) submitted a mineral access request for ${input.mineralsSummary}.`,
      badgeText: "Pending Admin Review",
      badgeColor: "#C2410C",
      badgeBg: "#FFF7ED",
      badgeBorder: "#FDBA74",
      title: "New Mineral Access Request",
      subtitle: `${input.customerName} requested coordinate access for ${input.mineralsList.length} strategic ${input.mineralsList.length === 1 ? "mineral" : "minerals"}. One approval will issue one passkey for the entire request.`,
      bodyHtml: `
        ${renderMineralsListHtml(input.mineralsList, "Requested Minerals")}
        ${detailsTable([
          { label: "Request Reference ID", value: input.requestId },
          { label: "Customer Name", value: input.customerName },
          { label: "Email Address", value: input.customerEmail },
          { label: "Phone Number", value: input.phoneNumber || "Not provided" },
          { label: "Submitted At", value: input.requestedAt },
          ...(input.notes && input.notes.trim()
            ? [{ label: "Purpose / Note", value: input.notes.trim() }]
            : []),
        ])}
      `,
      ctaLabel: "Review & Approve in Admin Dashboard",
      ctaUrl: reviewUrl,
    }),
  };
}

// Email 2: Access Approved -> Customer (ONE unique passkey for ALL approved minerals)
export function buildMineralApprovedPasskeyEmail(input: {
  customerName: string;
  requestId: string;
  approvedMinerals: string[];
  mineralsSummary: string;
  locationsSummary: string;
  passkey: string;
  expiresAt: string;
  adminNote?: string | null;
}): { subject: string; html: string; text: string } {
  const minerals =
    input.approvedMinerals.length > 0
      ? input.approvedMinerals
      : [input.mineralsSummary];
  const noteBlock = input.adminNote?.trim()
    ? `<p style="margin:12px 0 0 0; font-size:13px; color:#5D4E42; background-color:#FAF7F2; border-left:3px solid #C59965; padding:10px 12px; border-radius:6px;"><strong>Administration Note:</strong> ${esc(input.adminNote)}</p>`
    : "";

  const text = [
    `AL-AMRI GEO PLATFORM — Mineral & Geospatial Portal`,
    ``,
    `Dear ${input.customerName},`,
    ``,
    `Your mineral access request has been approved.`,
    `Your unique mineral access verification code (passkey) is:`,
    ``,
    `${input.passkey}`,
    ``,
    `Valid until: ${input.expiresAt} (bound to first activated device)`,
    ``,
    `Approved Minerals (${minerals.length}):`,
    ...minerals.map((m) => `- ${m}`),
    ``,
    `Request Reference ID: ${input.requestId}`,
    ...(input.adminNote?.trim()
      ? [`Administration Note: ${input.adminNote.trim()}`]
      : []),
    ``,
    `How to access your minerals:`,
    `1. Open the AL-AMRI Mineral & Geospatial Portal: ${PLATFORM_URL}`,
    `2. Open the Minerals section and select any approved mineral marker.`,
    `3. Choose Enter Passkey, paste or enter the code above, and click Verify & Continue.`,
  ].join("\n");

  return {
    subject: "Your Mineral Access Approved — AL-AMRI GEO PLATFORM",
    text,
    html: wrapEmailLayout({
      preheader: `Your mineral access passkey code is ${input.passkey}. Approved for ${minerals.length} ${minerals.length === 1 ? "mineral" : "minerals"} (${input.requestId}).`,
      badgeText: "Access Approved — One Passkey Issued",
      badgeColor: "#15803D",
      badgeBg: "#ECFDF5",
      badgeBorder: "#A7F3D0",
      title: "Mineral Access Request Approved",
      subtitle: "AL-AMRI GEO PLATFORM — Mineral & Geospatial Portal",
      bodyHtml: `
        <p style="margin:0 0 12px 0; font-size:14.5px; color:#1F1916;">
          Dear <strong>${esc(input.customerName)}</strong>,
        </p>
        <p style="margin:0 0 14px 0; color:#3F3329;">
          Your mineral access request has been reviewed and approved by the AL-AMRI administration team. Use your unique verification passkey code below to unlock all approved minerals:
        </p>

        <!-- Standalone Passkey Code Container -->
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background: linear-gradient(135deg, #FAF6EE 0%, #F4E6CE 100%); background-color:#FAF6EE; border:2px dashed #C59965; border-radius:16px; margin:20px 0;">
          <tr>
            <td style="padding:24px 20px; text-align:center;">
              <div style="font-size:11.5px; letter-spacing:1.4px; text-transform:uppercase; font-weight:700; color:#7F4D2C; margin-bottom:14px;">
                YOUR UNIQUE MINERAL ACCESS PASSKEY
              </div>
              <div style="display:inline-block; background-color:#FFFFFF; border:1.5px solid #D4A86A; border-radius:12px; padding:16px 26px; margin:0 auto 14px auto;">
                <span style="font-family: 'Courier New', Courier, monospace; font-size:25px; font-weight:700; letter-spacing:3px; color:#1F1916; white-space:nowrap; user-select:all; -webkit-user-select:all; -moz-user-select:all; -ms-user-select:all; -webkit-touch-callout:default; cursor:text;">${esc(input.passkey)}</span>
              </div>
              <div style="font-size:12px; color:#63584F;">
                Valid until: <strong>${esc(input.expiresAt)}</strong> &bull; Bound to first activated device
              </div>
            </td>
          </tr>
        </table>

        ${renderMineralsListHtml(minerals, "Your Approved Minerals")}

        ${detailsTable([
          { label: "Request Reference ID", value: input.requestId },
          { label: "Total Approved Minerals", value: `${minerals.length}` },
          { label: "Passkey Expiry", value: input.expiresAt },
        ])}
        ${noteBlock}

        <div style="margin-top:18px; padding:16px 18px; background-color:#FFFFFF; border:1px solid #E5DBCA; border-radius:12px;">
          <div style="font-weight:700; font-size:13.5px; color:#2D241C; margin-bottom:8px;">
            How to access your minerals:
          </div>
          <ol style="margin:0; padding-left:18px; font-size:13px; color:#4B3D30; line-height:1.7;">
            <li>Open the <strong>AL-AMRI Mineral &amp; Geospatial Portal</strong> at <a href="${PLATFORM_URL}" style="color:#7F4D2C; font-weight:600;">${PLATFORM_URL}</a>.</li>
            <li>Navigate to the <strong>Minerals</strong> section (<strong>المعادن والثروات التعدينية</strong>).</li>
            <li>Select any approved mineral marker and choose <strong>Enter Passkey</strong>.</li>
            <li>Enter your unique access passkey shown above and click <strong>Verify &amp; Continue</strong>.</li>
            <li>All minerals approved under your request will automatically unlock together — you do not need separate passkeys for individual minerals.</li>
          </ol>
        </div>

        <p style="margin:18px 0 4px 0; font-size:13.5px; color:#3F3329;">
          Thank you for using <strong>AL-AMRI GEO PLATFORM</strong>.
        </p>
        <p style="margin:4px 0 0 0; font-size:13px; color:#63584F;">
          Best regards,<br/>
          <strong>AL-AMRI GEO PLATFORM</strong><br/>
          Mineral &amp; Geospatial Administration Team
        </p>
      `,
      ctaLabel: "Open Mineral & Geospatial Portal",
      ctaUrl: PLATFORM_URL,
    }),
  };
}

// Email 3: Access Rejected / Revoked -> Customer
export function buildMineralRejectedOrRevokedEmail(input: {
  customerName: string;
  requestId: string;
  action: "Rejected" | "Revoked";
  mineralsList: string[];
  mineralsSummary: string;
  locationsSummary: string;
  reason?: string | null;
  reviewedAt: string;
}): { subject: string; html: string } {
  const isRevoked = input.action === "Revoked";
  const minerals =
    input.mineralsList.length > 0
      ? input.mineralsList
      : [input.mineralsSummary];
  return {
    subject: isRevoked
      ? "Mineral Access Passkey Revoked — AL-AMRI GEO PLATFORM"
      : "Mineral Access Request Update — AL-AMRI GEO PLATFORM",
    html: wrapEmailLayout({
      preheader: isRevoked
        ? `Your mineral access passkey (${input.requestId}) has been revoked.`
        : `Update on your mineral access request (${input.requestId}).`,
      badgeText: isRevoked ? "Access Revoked" : "Request Rejected",
      badgeColor: isRevoked ? "#475569" : "#B91C1C",
      badgeBg: isRevoked ? "#F1F5F9" : "#FEF2F2",
      badgeBorder: isRevoked ? "#CBD5E1" : "#FECACA",
      title: isRevoked ? "Mineral Access Revoked" : "Mineral Access Request Update",
      subtitle: `Dear ${input.customerName}, ${
        isRevoked
          ? "your previously granted access passkey for protected mineral coordinates has been revoked by an administrator."
          : "your mineral coordinate access request was not approved."
      }`,
      bodyHtml: `
        ${renderMineralsListHtml(minerals, isRevoked ? "Revoked Minerals" : "Requested Minerals")}
        ${detailsTable([
          { label: "Request Reference ID", value: input.requestId },
          { label: "Status", value: input.action },
          { label: "Administrator Note", value: input.reason || "No additional note provided." },
          { label: "Updated At", value: input.reviewedAt },
        ])}
      `,
      ctaLabel: "Open AL-AMRI GEO PLATFORM",
      ctaUrl: PLATFORM_URL,
    }),
  };
}
