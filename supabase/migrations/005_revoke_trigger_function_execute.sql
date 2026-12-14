-- Least privilege: trigger functions are never called through the Data API.
-- Triggers do not need EXECUTE at fire time, so only direct RPC exposure is removed.
SET LOCAL lock_timeout = '3s';
REVOKE EXECUTE ON FUNCTION
    public.trg_appointments_log_status_history(),
    public.trg_appointments_state_machine(),
    public.trg_customers_normalize_phone(),
    public.trg_prevent_ledger_mutation(),
    public.trg_protect_customer_phone_update(),
    public.trg_protect_staff_profile_escalation(),
    public.trg_services_audit_price(),
    public.trg_services_soft_delete_sync(),
    public.trg_set_updated_at(),
    public.trg_validate_appointment_item_insert(),
    public.trg_validate_payment_transaction()
FROM PUBLIC, anon, authenticated;
