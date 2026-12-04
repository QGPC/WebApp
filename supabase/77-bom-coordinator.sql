-- =====================================================================
-- 77-bom-coordinator.sql  (run once in the Supabase SQL editor, after 76)
-- Renames the role "Block of the Month Chair" to "Block of the Month Coordinator".
-- Only the displayed name changes. The role key stays bom_chair, so whoever holds
-- the role keeps it and no permissions change.
-- Safe to run twice. If 58 is ever run again, run this after it.
-- =====================================================================

update public.roles set label = 'Block of the Month Coordinator' where role_key = 'bom_chair';
