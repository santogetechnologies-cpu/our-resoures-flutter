// Responsive HTML Email Templates for Al-Amri Geo Platform (Resend)
// Clean white background, bronze/gold corporate identity, responsive layout.

export const PLATFORM_URL = "https://webapp.alamrigeo.com";
export const ADMIN_URL = "https://webapp.alamrigeo.com/admin";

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
            <td style="background-color:#FAF7F2; border-top:1px solid #E7DFD3; padding: 18px 32px; font-size:12px; line-height:1.5; color:#8E8276; text-align:center;">
              Al-Amri Interactive Platform for Earth Sciences &amp; Natural Wealth<br/>
              <a href="${PLATFORM_URL}" style="color:#7F4D2C; text-decoration:none; font-weight:600;">${PLATFORM_URL}</a>
              &bull; Automated security notification — please do not reply directly.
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
  return `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background-color:#FAF7F2; border:1px solid #E7DFD3; border-radius:10px; border-collapse:collapse; margin-top:10px;">
    ${trs}
  </table>`;
}

// Email 1: New 11 Minerals Access Request -> Admin
export function buildMineralRequestAdminEmail(input: {
  requestId: string;
  customerName: string;
  customerEmail: string;
  phoneNumber: string;
  requestedAt: string;
  mineralsSummary: string;
  locationsSummary: string;
  notes?: string | null;
}): { subject: string; html: string } {
  const reviewUrl = `${ADMIN_URL}?section=requests&requestId=${encodeURIComponent(input.requestId)}`;
  return {
    subject: `New Mineral Access Request: ${input.mineralsSummary}`,
    html: wrapEmailLayout({
      preheader: `${input.customerName} (${input.customerEmail}) submitted a mineral access request for ${input.mineralsSummary}.`,
      badgeText: "Pending Admin Review",
      badgeColor: "#C2410C",
      badgeBg: "#FFF7ED",
      badgeBorder: "#FDBA74",
      title: input.mineralsSummary,
      subtitle:
        `A visitor submitted an access request for protected ${input.mineralsSummary} geographical coordinates. Review their details in the Admin Dashboard to approve and issue a passkey, or reject.`,
      bodyHtml:
        detailsTable([
          { label: "Request ID", value: input.requestId },
          { label: "Customer Full Name", value: input.customerName },
          { label: "Phone Number", value: input.phoneNumber || "Not provided" },
          { label: "Email Address", value: input.customerEmail },
          { label: "Request Date & Time", value: input.requestedAt },
          { label: "Request Type", value: "Mineral Coordinate Access" },
          { label: "Requested Mineral(s)", value: input.mineralsSummary },
          { label: "Location(s)", value: input.locationsSummary },
          ...(input.notes && input.notes.trim()
            ? [{ label: "Notes", value: input.notes.trim() }]
            : []),
        ]),
      ctaLabel: "Review in Admin Dashboard",
      ctaUrl: reviewUrl,
    }),
  };
}

// Email 2: Access Approved -> Customer (with unique passkey, NO customer login needed)
export function buildMineralApprovedPasskeyEmail(input: {
  customerName: string;
  requestId: string;
  mineralsSummary: string;
  locationsSummary: string;
  passkey: string;
  expiresAt: string;
  adminNote?: string | null;
}): { subject: string; html: string } {
  const noteBlock = input.adminNote?.trim()
    ? `<p style="margin:12px 0 0 0; font-size:13px; color:#475569;"><strong>Administrator Note:</strong> ${esc(input.adminNote)}</p>`
    : "";

  return {
    subject: `Your ${input.mineralsSummary} Access Has Been Approved`,
    html: wrapEmailLayout({
      preheader:
        `Your access request for ${input.mineralsSummary} has been approved. Enter the secure passkey inside the Minerals portal to unlock coordinates.`,
      badgeText: "Access Approved — Passkey Issued",
      badgeColor: "#15803D",
      badgeBg: "#ECFDF5",
      badgeBorder: "#A7F3D0",
      title: input.mineralsSummary,
      subtitle: `Hello ${input.customerName}, your request (${input.requestId}) for protected ${input.mineralsSummary} coordinates has been approved.`,
      bodyHtml: `
        <p style="margin:0 0 14px 0;">
          No account or password is required. Simply enter your unique passkey below inside the Minerals section to unlock authorized mineral map markers and exact Latitude &amp; Longitude coordinates.
        </p>

        <!-- Secure Passkey Box -->
        <div style="background-color:#FAF6EE; border:2px dashed #C59965; border-radius:12px; padding:18px 20px; text-align:center; margin:16px 0;">
          <div style="font-size:11px; letter-spacing:1.2px; text-transform:uppercase; font-weight:700; color:#7F4D2C;">
            YOUR UNIQUE ACCESS PASSKEY
          </div>
          <div style="font-family: 'Courier New', Courier, monospace; font-size:24px; font-weight:700; letter-spacing:2.5px; color:#1F1916; margin:8px 0;">
            ${esc(input.passkey)}
          </div>
          <div style="font-size:12px; color:#63584F;">
            Valid until: <strong>${esc(input.expiresAt)}</strong>
          </div>
        </div>

        ${detailsTable([
          { label: "Request ID", value: input.requestId },
          { label: "Approved Mineral(s)", value: input.mineralsSummary },
          { label: "Location(s)", value: input.locationsSummary },
          { label: "Passkey Expiry", value: input.expiresAt },
        ])}
        ${noteBlock}

        <div style="margin-top:18px; padding:14px 16px; background-color:#FFFFFF; border:1px solid #E5DBCA; border-radius:10px;">
          <div style="font-weight:700; font-size:13.5px; color:#2D241C; margin-bottom:6px;">
            How to Access Your Approved Mineral Locations:
          </div>
          <ol style="margin:0; padding-left:18px; font-size:13px; color:#4B3D30; line-height:1.6;">
            <li>Open the platform at <a href="${PLATFORM_URL}" style="color:#7F4D2C;">${PLATFORM_URL}</a> and navigate to <strong>المعادن والثروات التعدينية</strong> (Minerals).</li>
            <li>Select <strong>${esc(input.mineralsSummary)}</strong> and click a map location marker to open the secure passkey prompt.</li>
            <li>Enter the access passkey above and click <strong>Verify &amp; Continue</strong>.</li>
            <li>Authorized mineral locations and exact Latitude &amp; Longitude coordinates will unlock until passkey expiry.</li>
          </ol>
        </div>
      `,
      ctaLabel: "Open Al-Amri Geo Platform",
      ctaUrl: PLATFORM_URL,
    }),
  };
}

// Email 3: Access Rejected / Revoked -> Customer
export function buildMineralRejectedOrRevokedEmail(input: {
  customerName: string;
  requestId: string;
  action: "Rejected" | "Revoked";
  mineralsSummary: string;
  locationsSummary: string;
  reason?: string | null;
  reviewedAt: string;
}): { subject: string; html: string } {
  const isRevoked = input.action === "Revoked";
  return {
    subject: isRevoked
      ? `Notice: Your ${input.mineralsSummary} Access Has Been Revoked`
      : `Access Request Update: ${input.mineralsSummary}`,
    html: wrapEmailLayout({
      preheader: isRevoked
        ? `Your access passkey for ${input.mineralsSummary} has been revoked.`
        : `Update on your ${input.mineralsSummary} access request (${input.action}).`,
      badgeText: isRevoked ? "Access Revoked" : "Request Rejected",
      badgeColor: isRevoked ? "#475569" : "#B91C1C",
      badgeBg: isRevoked ? "#F1F5F9" : "#FEF2F2",
      badgeBorder: isRevoked ? "#CBD5E1" : "#FECACA",
      title: input.mineralsSummary,
      subtitle: `Hello ${input.customerName}, ${
        isRevoked
          ? `your previously granted access passkey for ${input.mineralsSummary} coordinates has been revoked by an administrator.`
          : `your request for protected ${input.mineralsSummary} geographical coordinates was not approved.`
      }`,
      bodyHtml: `
        ${detailsTable([
          { label: "Request ID", value: input.requestId },
          { label: "Mineral(s)", value: input.mineralsSummary },
          { label: "Location(s)", value: input.locationsSummary },
          { label: "Status", value: input.action },
          { label: "Administrator Note", value: input.reason || "No additional note provided." },
          { label: "Updated At", value: input.reviewedAt },
        ])}
      `,
      ctaLabel: "Open Platform",
      ctaUrl: PLATFORM_URL,
    }),
  };
}
