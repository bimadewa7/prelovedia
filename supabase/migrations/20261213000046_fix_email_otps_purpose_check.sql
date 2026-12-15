-- Allow register_verify and register_verified_grant purposes used by rpc_register_otp_action
-- and trg_users_require_register_otp in public.email_otps.

ALTER TABLE public.email_otps
  DROP CONSTRAINT IF EXISTS email_otps_purpose_check;

ALTER TABLE public.email_otps
  ADD CONSTRAINT email_otps_purpose_check
  CHECK (purpose = ANY (ARRAY[
    'register'::text,
    'register_verify'::text,
    'register_verified_grant'::text,
    'reset_password'::text,
    'change_email'::text,
    'change_password'::text
  ]));
