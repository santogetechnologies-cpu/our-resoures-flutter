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

// 1. New Customer Registration -> Admin
export function buildCustomerRegisteredAdminEmail(input: {
  fullName: string;
  email: string;
  mobileNumber: string;
  registeredAt: string;
  userId: string;
}): { subject: string; html: string } {
  const viewUrl = `${ADMIN_URL}?section=users&userId=${encodeURIComponent(input.userId)}`;
  return {
    subject: `New Customer Registration Pending Approval — ${input.fullName}`,
    html: wrapEmailLayout({
      preheader: `New customer registration from ${input.fullName} (${input.email}) requires administrator review.`,
      badgeText: "Pending Registration Approval",
      badgeColor: "#C2410C",
      badgeBg: "#FFF7ED",
      badgeBorder: "#FDBA74",
      title: "New Customer Account Registered",
      subtitle:
        "A new customer submitted a registration request and is awaiting administrator approval before accessing protected platform features.",
      bodyHtml:
        detailsTable([
          { label: "Customer Full Name", value: input.fullName },
          { label: "Email Address", value: input.email },
          { label: "Phone Number", value: input.mobileNumber || "Not provided" },
          { label: "Registration Date & Time", value: input.registeredAt },
          { label: "Customer ID", value: input.userId },
          { label: "Account Status", value: "Pending Approval" },
        ]),
      ctaLabel: "View Customer in Admin Dashboard",
      ctaUrl: viewUrl,
    }),
  };
}

// 2. Customer Account Verified & Approved -> Customer
export function buildCustomerApprovedEmail(input: {
  fullName: string;
  email: string;
  approvedAt: string;
}): { subject: string; html: string } {
  return {
    subject: "Your Al-Amri Geo Platform Account Has Been Verified & Approved",
    html: wrapEmailLayout({
      preheader: "Your customer account has been verified and approved by an administrator.",
      badgeText: "Account Verified & Approved",
      badgeColor: "#15803D",
      badgeBg: "#ECFDF5",
      badgeBorder: "#A7F3D0",
      title: `Account Verified — Welcome, ${input.fullName}`,
      subtitle:
        "Your registration on the Al-Amri Interactive Platform has been verified and approved by an administrator.",
      bodyHtml: `
        <p style="margin:0 0 12px 0;">
          Your email address and customer account are now verified. You can sign in with your registered email address to access permitted geospatial modules, request 11 Minerals exact coordinates, and track your approvals online.
        </p>
        ${detailsTable([
          { label: "Account Name", value: input.fullName },
          { label: "Registered Email", value: input.email },
          { label: "Verification Status", value: "Verified & Approved" },
          { label: "Verified At", value: input.approvedAt },
        ])}
      `,
      ctaLabel: "Sign In to Al-Amri Geo Platform",
      ctaUrl: PLATFORM_URL,
    }),
  };
}

// 3. Customer Account Rejected -> Customer
export function buildCustomerRejectedEmail(input: {
  fullName: string;
  email: string;
  rejectionReason?: string | null;
  rejectedAt: string;
}): { subject: string; html: string } {
  const reasonBlock = input.rejectionReason?.trim()
    ? `<div style="margin-top:14px; padding:12px 14px; background-color:#FEF2F2; border:1px solid #FECACA; border-radius:10px; color:#991B1B; font-size:13.5px;">
        <strong>Administrator Note:</strong><br/>${esc(input.rejectionReason)}
       </div>`
    : "";

  return {
    subject: "Update on Your Al-Amri Geo Platform Registration",
    html: wrapEmailLayout({
      preheader: "Your customer registration request could not be approved at this time.",
      badgeText: "Registration Rejected",
      badgeColor: "#B91C1C",
      badgeBg: "#FEF2F2",
      badgeBorder: "#FECACA",
      title: "Registration Not Approved",
      subtitle: `Hello ${input.fullName}, unfortunately your account registration on the Al-Amri Geo Platform was not approved.`,
      bodyHtml: `
        <p style="margin:0 0 12px 0;">
          Access to protected platform modules remains restricted for unapproved accounts. If you believe this was in error, please contact our administrative team.
        </p>
        ${detailsTable([
          { label: "Account Name", value: input.fullName },
          { label: "Email Address", value: input.email },
          { label: "Status", value: "Rejected" },
          { label: "Reviewed At", value: input.rejectedAt },
        ])}
        ${reasonBlock}
      `,
    }),
  };
}

// 4. 11 Minerals Access Requested -> Admin
export function buildMineralRequestAdminEmail(input: {
  customerName: string;
  customerEmail: string;
  customerId: string;
  mobileNumber?: string;
  requestedAt: string;
  mineralsSummary: string;
  locationsSummary: string;
  notes?: string | null;
}): { subject: string; html: string } {
  return {
    subject: `New 11 Minerals Access Request — ${input.customerName}`,
    html: wrapEmailLayout({
      preheader: `${input.customerName} requested 11 Minerals coordinate access.`,
      badgeText: "11 Minerals Access Request",
      badgeColor: "#C2410C",
      badgeBg: "#FFF7ED",
      badgeBorder: "#FDBA74",
      title: "New 11 Minerals Access Request",
      subtitle:
        "An approved customer submitted a request to access protected 11 Minerals geographical coordinates. Review and approve in the Admin Dashboard to issue a secure passkey.",
      bodyHtml:
        detailsTable([
          { label: "Customer Name", value: input.customerName },
          { label: "Customer Email", value: input.customerEmail },
          { label: "Customer ID", value: input.customerId },
          { label: "Mobile Number", value: input.mobileNumber || "Not provided" },
          { label: "Request Type", value: "11 Minerals Access" },
          { label: "Requested Mineral(s)", value: input.mineralsSummary },
          { label: "Requested Location(s)", value: input.locationsSummary },
          { label: "Purpose / Request Note", value: input.notes || "—" },
          { label: "Request Date & Time", value: input.requestedAt },
        ]),
      ctaLabel: "Review in Admin Dashboard",
      ctaUrl: `${ADMIN_URL}?section=requests`,
    }),
  };
}

// 5. 11 Minerals Access Approved with Passkey -> Customer
export function buildMineralApprovedPasskeyEmail(input: {
  customerName: string;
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
    subject: "Your 11 Minerals Access Request Has Been Approved",
    html: wrapEmailLayout({
      preheader: "Your 11 Minerals access request has been approved. Use the secure passkey inside to activate access.",
      badgeText: "Access Approved — Passkey Issued",
      badgeColor: "#15803D",
      badgeBg: "#ECFDF5",
      badgeBorder: "#A7F3D0",
      title: "Your 11 Minerals Access Is Approved",
      subtitle: `Hello ${input.customerName}, your request for protected 11 Minerals exact coordinates has been approved.`,
      bodyHtml: `
        <p style="margin:0 0 14px 0;">
          For security, your passkey is time-limited and tied strictly to your registered account. Enter this passkey inside the platform to unlock your approved coordinates.
        </p>

        <!-- Secure Passkey Box -->
        <div style="background-color:#FAF6EE; border:2px dashed #C59965; border-radius:12px; padding:18px 20px; text-align:center; margin:16px 0;">
          <div style="font-size:11px; letter-spacing:1.2px; text-transform:uppercase; font-weight:700; color:#7F4D2C;">
            YOUR SECURE ACCESS PASSKEY
          </div>
          <div style="font-family: 'Courier New', Courier, monospace; font-size:24px; font-weight:700; letter-spacing:2.5px; color:#1F1916; margin:8px 0;">
            ${esc(input.passkey)}
          </div>
          <div style="font-size:12px; color:#63584F;">
            Valid until: <strong>${esc(input.expiresAt)}</strong>
          </div>
        </div>

        ${detailsTable([
          { label: "Approved Mineral(s)", value: input.mineralsSummary },
          { label: "Location(s)", value: input.locationsSummary },
          { label: "Passkey Expiry", value: input.expiresAt },
        ])}
        ${noteBlock}

        <div style="margin-top:18px; padding:14px 16px; background-color:#FFFFFF; border:1px solid #E5DBCA; border-radius:10px;">
          <div style="font-weight:700; font-size:13.5px; color:#2D241C; margin-bottom:6px;">
            How to Activate 11 Minerals Access:
          </div>
          <ol style="margin:0; padding-left:18px; font-size:13px; color:#4B3D30; line-height:1.6;">
            <li>Open the platform and go to <strong>المعادن والثروات التعدينية</strong> (Minerals).</li>
            <li>Select an approved mineral on the map or open <strong>11 Minerals Access / My Requests</strong>.</li>
            <li>Sign in with your approved email and enter the passkey above in <strong>Verify Passkey</strong>.</li>
            <li>Exact geographical coordinates (Latitude &amp; Longitude) will unlock immediately until passkey expiry.</li>
          </ol>
        </div>
      `,
      ctaLabel: "Open Platform & Activate Access",
      ctaUrl: PLATFORM_URL,
    }),
  };
}

// 6. 11 Minerals Access Rejected / Revoked -> Customer
export function buildMineralRejectedOrRevokedEmail(input: {
  customerName: string;
  action: "Rejected" | "Revoked";
  mineralsSummary: string;
  locationsSummary: string;
  reason?: string | null;
  reviewedAt: string;
}): { subject: string; html: string } {
  const isRevoked = input.action === "Revoked";
  return {
    subject: isRevoked
      ? "Notice: Your 11 Minerals Coordinate Access Has Been Revoked"
      : "Update on Your 11 Minerals Access Request",
    html: wrapEmailLayout({
      preheader: `Your 11 Minerals access request status is now ${input.action}.`,
      badgeText: isRevoked ? "Access Revoked" : "Request Rejected",
      badgeColor: isRevoked ? "#475569" : "#B91C1C",
      badgeBg: isRevoked ? "#F1F5F9" : "#FEF2F2",
      badgeBorder: isRevoked ? "#CBD5E1" : "#FECACA",
      title: isRevoked
        ? "11 Minerals Access Revoked"
        : "11 Minerals Access Request Declined",
      subtitle: `Hello ${input.customerName}, ${
        isRevoked
          ? "your previously granted access to protected coordinates has been revoked by an administrator."
          : "your request for protected 11 Minerals exact coordinates was not approved."
      }`,
      bodyHtml: `
        ${detailsTable([
          { label: "Mineral(s)", value: input.mineralsSummary },
          { label: "Location(s)", value: input.locationsSummary },
          { label: "Status", value: input.action },
          { label: "Administrator Response", value: input.reason || "No note provided." },
          { label: "Updated At", value: input.reviewedAt },
        ])}
      `,
      ctaLabel: "Open Platform",
      ctaUrl: PLATFORM_URL,
    }),
  };
}

// 7. Customer Account Deleted by Admin -> Customer
export function buildCustomerDeletedEmail(input: {
  fullName: string;
  email: string;
  deletedAt: string;
  reason?: string | null;
}): { subject: string; html: string } {
  const reasonBlock = input.reason?.trim()
    ? `<div style="margin-top:14px; padding:12px 14px; background-color:#FEF2F2; border:1px solid #FECACA; border-radius:10px; color:#991B1B; font-size:13.5px;">
        <strong>Administrator Note:</strong><br/>${esc(input.reason)}
       </div>`
    : "";

  return {
    subject: "Notice: Your Al-Amri Geo Platform Account Has Been Removed",
    html: wrapEmailLayout({
      preheader: "Your customer account on the Al-Amri Geo Platform has been removed by an administrator.",
      badgeText: "Account Deleted",
      badgeColor: "#B91C1C",
      badgeBg: "#FEF2F2",
      badgeBorder: "#FECACA",
      title: "Customer Account Deleted",
      subtitle: `Hello ${input.fullName}, your registered account on the Al-Amri Geo Platform and its associated location access requests have been removed by an administrator.`,
      bodyHtml: `
        <p style="margin:0 0 12px 0;">
          If you still require access in the future or believe this deletion was made in error, please contact our administrative team or submit a new registration.
        </p>
        ${detailsTable([
          { label: "Account Name", value: input.fullName },
          { label: "Email Address", value: input.email },
          { label: "Account Status", value: "Deleted" },
          { label: "Deleted At", value: input.deletedAt },
        ])}
        ${reasonBlock}
      `,
    }),
  };
}
