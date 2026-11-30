-- Membutuhkan hak CREATE ROLE. Password akun BI disetel terpisah di luar Git.
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bi_viewer') THEN
  CREATE ROLE bi_viewer NOLOGIN;
 END IF;
END $$;
GRANT USAGE ON SCHEMA public TO bi_viewer;
GRANT SELECT ON public.dm_kpi_koridor_halte, public.dm_kpi_waktu,
 public.dm_kpi_tarif, public.dm_kpi_bank, public.dm_data_quality TO bi_viewer;
-- Tidak memberi akses schema raw/staging/DWH atau mengubah password role lama.
