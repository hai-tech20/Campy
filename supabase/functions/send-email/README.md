# `send-email` Edge Function

Sends Supabase Auth emails (password recovery, signup confirmation, magic link,
invite, email change) for **Campy** through the [Resend](https://resend.com)
REST API. It is intended to be used as a Supabase Auth **Send Email Hook**.

- Runtime: Deno (Supabase Edge Functions)
- Env secrets: `RESEND_API_KEY`, `RESEND_FROM` (defaults to `Campy <no-reply@campy.app>`)
- Response contract: `200 { "ok": true }` on success; non-2xx with a JSON error otherwise

## Setup

1. **Get a Resend API key and verify a sending domain.**
   Create an account at [resend.com](https://resend.com), add a sending domain,
   and complete the DNS verification steps. Copy the API key (`re_...`).

2. **Set the function secrets.**
   ```bash
   supabase secrets set RESEND_API_KEY=re_xxx RESEND_FROM="Campy <no-reply@yourdomain>"
   ```
   `RESEND_FROM` must be an address on a domain you verified in Resend.

3. **Deploy the function.**
   ```bash
   supabase functions deploy send-email --no-verify-jwt
   ```
   `--no-verify-jwt` is required: the Auth hook calls this function without a
   user JWT, so JWT verification must be disabled.

4. **Enable the "Send Email" hook.**
   In the Supabase Dashboard go to **Authentication → Hooks**, enable the
   **Send Email** hook and point it at this function. Alternatively configure it
   via `config.toml` (`[auth.hook.send_email]` with
   `enabled = true` and the function URI). Make sure the function does **not**
   require JWT verification.

5. **Confirm the Auth email templates.**
   Ensure the relevant Auth email template includes the OTP token where
   applicable, e.g. `{{ .Token }}` (the 6-digit code). This function renders that
   token prominently in the email.

6. **Flutter flow used by the app.**
   ```
   auth.resetPasswordForEmail(email)
     -> user receives OTP via Resend
     -> auth.verifyOTP(email: email, token: code, type: OtpType.recovery)
     -> auth.updateUser(UserAttributes(password: newPassword))
   ```

## Notes

- The handler reads the documented `email_data` object but is defensive: it also
  tolerates a flat body (`token`, `email_action_type` at the root) and a missing
  `user.email` (falls back to a root-level `email`).
- The email is self-contained HTML with an orange (`#F36B21`) accent and no
  external assets.
