# Asal berkas dan checksum

Checksum SHA-256 mengacu berkas asal sebelum adaptasi. Versi aktif yang diubah
dijelaskan dalam architecture_changes.md. Paket asli dipertahankan pada arsip lokal;
arsip dan kredensial tidak masuk Git.

| Asal | Lokasi aktif | SHA-256 asal |
|---|---|---|
| `M5_AnggotaC_Handover/runner.py` | `runner.py` | `8412e5e5ff59ef5de69be533963da69013b75df46e9cdc3d6b1ff89ea0e74cc0` |
| `M5_AnggotaC_Handover/scripts/test_error_handling_m5.py` | `scripts/test_error_handling.py` | `af6fb4b042685648d3b3872853ed74bd63c09a6898c4b395cb8f505b123be958` |
| `M5_AnggotaC_Handover/scripts/stress_test_m5.py` | `scripts/stress_test.py` | `0e266649d9e5369653daf12ff64b10f4f9fd5b12e73f8433a5a42da57f6b3b97` |
| `sql/01_ingestion_control.sql` | `sql/setup/01_ingestion_control.sql` | `10cbdca1dea6c541c2d35eed81c679a8ebf70c06b3388c9ba9210dfad08cfd37` |
| `sql/02_verify_batch.sql` | `sql/verify/verify_ingestion.sql` | `70de56476debcf7313af251b732879cb6d25514aedec04a67d684bd75b88e14f` |
| `M5_AnggotaC_Handover/sql/M5_AnggotaC_Alert_Setup.sql` | `sql/setup/07_alerts.sql` | `27494dca449d219e8bb719e2a51571742e62c01c28cb084863d39396c57b64a4` |
| `sql/M5_AnggotaB_KPI_DataQuality.sql` | `sql/setup/09_quarantine_metrics.sql` | `b6b9ae21283e9742aa09f67588e36fd97968956736eb5146637842020d46f73f` |
| `docs/M5_Perbaikan_KPI_Karantina.md` | `docs/quarantine_metric_fix.md` | `fd9a41fd1da3ade1391a5971270a28baba01aec0b8c7337a99f89aa92cc2c828` |
| `M5_AnggotaC_Handover/evidence/anggota_c/error_handling_results.json` | `evidence/testing/2026-11-23/error_handling_results.json` | `c5dbceb541c9fd83d24d486e0decac71a50670f8ae19abdc826531d4cc1eae8f` |
| `M5_AnggotaC_Handover/evidence/anggota_c/ss1_pipeline_health_summary.jpg` | `evidence/testing/2026-11-23/pipeline_health_summary.jpg` | `6958e5a688af59fdc5044dbf73b38f5270286c3dea30ecd17adbfac0cec316d3` |
| `M5_AnggotaC_Handover/evidence/anggota_c/ss2_pipeline_alerts_table.jpg` | `evidence/testing/2026-11-23/pipeline_alerts.jpg` | `831bdb8e7dfd1ba642a402b818daf75f8bfc5cf35757b536cebed9fbca9e4d8f` |
| `M5_AnggotaC_Handover/evidence/anggota_c/ss3_error_handling_logs_s2_s5.jpg` | `evidence/testing/2026-11-23/error_handling_logs.jpg` | `1b483d966d9283424f3d3dcaabf3738fd9f19871e55057ba7096dbe42adc9d0e` |
| `M5_AnggotaC_Handover/evidence/anggota_c/ss4_concurrency_before_after_logs.jpg` | `evidence/testing/2026-11-23/concurrency_comparison.jpg` | `a67e0e2a941d3e2ec826a81429f68b7d65c1a12ce240b6417add938715f2950d` |
| `M5_AnggotaC_Handover/evidence/anggota_c/ss5_final_dq_gate_passed.jpg` | `evidence/testing/2026-11-23/quality_gate_results.jpg` | `a75d7f7b6595b4e4792bc1c6713693694bee8c63db87f065e3abccfd614bfd1c` |
| `M5_AnggotaC_Handover/evidence/anggota_c/stress_test_results.json` | `evidence/testing/2026-11-23/stress_test_results.json` | `e193bce75f88fe0dd60385dea62820412af4618e6fc960b4f9765e19e14e333c` |
| `M5_AnggotaC_Handover/logs/alerts_m5_test.jsonl` | `evidence/testing/2026-11-23/alerts.jsonl` | `48f1dc97cfd42d36b31379f445966009a4e642f398139ae184176bf5964be14d` |
| `M5_AnggotaC_Handover/docs/M5_AnggotaC_ErrorHandling_StressTest.md` | `docs/testing_original.md` | `59fa0b5529c76998d767ada2f4cd42ab9030aec5a4e75b86df61cf3f2e5ccdeb` |

## Pemindahan arsip setelah validasi

| Lokasi asal | Arsip lokal | SHA-256 asal |
|---|---|---|
| `M5_anggota A` | `archive/handover/anggota_a` | `Paket direktori; checksum berkas terpilih pada tabel awal` |
| `M5_AnggotaC_Handover` | `archive/handover/anggota_c` | `Paket direktori; checksum berkas terpilih pada tabel awal` |
| `M5_AnggotaC_Handover.zip` | `archive/packages/M5_AnggotaC_Handover.zip` | `ce9fa23c1c97a3b7631979d062ac002831bde3bd50d3aa0a02d941f2f979c1e1` |
| `tugas-akhir-DatEng.zip` | `archive/packages/tugas-akhir-DatEng.zip` | `3c48bd6f404479d2af1c2fcf63c6c72639a3d270d1eb92058d019ef5fdb5c59e` |
| `sql/01_ingestion_control.sql` | `archive/history/sql/01_ingestion_control.sql` | `10cbdca1dea6c541c2d35eed81c679a8ebf70c06b3388c9ba9210dfad08cfd37` |
| `sql/02_verify_batch.sql` | `archive/history/sql/02_verify_batch.sql` | `70de56476debcf7313af251b732879cb6d25514aedec04a67d684bd75b88e14f` |
| `sql/M4_AnggotaA_DataMart.sql` | `archive/history/sql/M4_AnggotaA_DataMart.sql` | `3d87d6249e3db9260877489c23061cd11f1ca7962a2b24b46a62879dc788c6e2` |
| `sql/M4_AnggotaC_Governance_Security.sql` | `archive/history/sql/M4_AnggotaC_Governance_Security.sql` | `53e8826efcb9954f090d6135a673e8a7d11f3fac4d9a06ec51057db971a09846` |
| `sql/M5_AnggotaB_KPI_DataQuality.sql` | `archive/history/sql/M5_AnggotaB_KPI_DataQuality.sql` | `b6b9ae21283e9742aa09f67588e36fd97968956736eb5146637842020d46f73f` |
| `sql/P10_AnggotaA_Cleansing.sql` | `archive/history/sql/P10_AnggotaA_Cleansing.sql` | `547b0e27f348e21fa51b55001eaa4fd7933884bf85b5d3ddfd39d6fbaead4916` |
| `sql/P10_AnggotaD_Verifikasi.sql` | `archive/history/sql/P10_AnggotaD_Verifikasi.sql` | `d4120133b78704c115ef4894f8f366598e8a8819b9dcc85deaeee58de8458376` |
| `sql/P10_Pipeline_Full_Milestone3.sql` | `archive/history/sql/P10_Pipeline_Full_Milestone3.sql` | `97848bfa14df638cecbea55d4d73b0e84612cde36eeffc2bbea27a5074528ff2` |
| `sql/p10_progressanggotab.sql` | `archive/history/sql/p10_progressanggotab.sql` | `79a8a2399c5156b99a8e001c6b30ede6da943062b0ad623f1bd9b82c0c2c8f57` |
| `docs/M5_Perbaikan_KPI_Karantina.md` | `archive/history/docs/M5_Perbaikan_KPI_Karantina.md` | `fd9a41fd1da3ade1391a5971270a28baba01aec0b8c7337a99f89aa92cc2c828` |
| `docs/milestone2_implementation_plan.md` | `archive/history/docs/milestone2_implementation_plan.md` | `356acdd661921d9f80378f0cdfba85c8e0601833b0498782fa0ffab2e4767a22` |
| `docs/testing_original.md` | `archive/history/docs/testing_original.md` | `59fa0b5529c76998d767ada2f4cd42ab9030aec5a4e75b86df61cf3f2e5ccdeb` |
| `IMPLEMENTATION_STATUS.md` | `archive/history/implementation_status_m2.md` | `3ed12b587252992146ca342da15de71159b790dac95a60ecc73e09dd0c175a1f` |
| `evidence/verification_local.txt` | `archive/history/evidence/verification_local.txt` | `6790255debec60ab2f34cf2c0a00ee485b23d862b380c51475818192c4c8d466` |
| `tmp_m5_review` | `archive/integration_tools` | `Paket direktori; checksum berkas terpilih pada tabel awal` |

## Checksum versi aktif setelah adaptasi

| Berkas | SHA-256 |
|---|---|
| `runner.py` | `3234db5a33509e7b4dd46641c9ece5403cd358e1b7d041a25554ca1ac8d658a4` |
| `sql/operations/cleanse_transactions.sql` | `62af7542fe4daa15cda91db1f621e7f82e7bf743e342196622d173f46f792477` |
| `sql/setup/01_ingestion_control.sql` | `8c7a2932b659aa513e86311084c5f831d955d57325ac00171bf0d4540d6607ae` |
| `sql/setup/02_staging_schema.sql` | `443b77e5a524c5f616fac5c0c0a5adc3ddcffb10baeff0404e8eddbb522d2853` |
| `sql/setup/03_warehouse_schema.sql` | `0094c929c76825efe81f1e4440c0af2e2d2c46715b6f99fe0850951dbec0a9ec` |
| `sql/setup/04_transform_procedure.sql` | `ba41d821db673c22b3837beb6d74e09d9ae213ee7b240a556040eca59eb36048` |
| `sql/setup/05_data_mart_views.sql` | `7b2dbee14595678ed1f16f3d9b154a1a27370f51dcfa89d82145c95bda1535a8` |
| `sql/setup/06_orchestration_quality_gate.sql` | `43deb5aa42949ac2bc5523d2ff10a2efa38d574ae47d9ffa6f1b1ca1ed1731e9` |
| `sql/setup/07_alerts.sql` | `58426af20b6ed60a4c5ff3d1f4ad1d9d45745cfeeb5a13f3f5a9430cc038e191` |
| `sql/setup/08_dashboard_access.sql` | `15b8a5161e2adc29ac6aee53af1b4817e7b38946d8a151861e8f152b09705433` |
| `sql/setup/09_quarantine_metrics.sql` | `b6b9ae21283e9742aa09f67588e36fd97968956736eb5146637842020d46f73f` |
| `sql/verify/verify_ingestion.sql` | `70de56476debcf7313af251b732879cb6d25514aedec04a67d684bd75b88e14f` |
| `sql/verify/verify_pipeline.sql` | `a0d5a05bb7fd1c9aed2fe5bf904cecc1cbeeca12a7176cad8ca539b1d54662ba` |
| `scripts/ingest.py` | `6883777bc6ff2744b3dd8ae519750bb056d0572385a35e668b5c1631ca9305a4` |
| `scripts/register_scheduler.ps1` | `ffaea975b71a51a81502b649bdd8dee45e697f2577e2ee5cb1d04ac621ddbffd` |
| `scripts/setup_pipeline.py` | `12575747e9b64389df3fa311ef7a70ea16619db4dfd3120acb533cf1ab6dcf36` |
| `scripts/setup_project.py` | `756847192211aeae02373b4bdb2f9a8006696dfa97f121acd0bf029c7b13de36` |
| `scripts/stress_test.py` | `d030d4d613d2a3a9c375c8a38b105a6447d0b63d0ce67b0db4eb9cbe5fb7e16f` |
| `scripts/test_error_handling.py` | `0f99742a1348ad4a8df395c21a9208add108a77dad2fa2e4025c41bf6e577053` |
| `scripts/test_safety.py` | `c97c4d523717d8a37cb2e155607c667a8e58ce2997ec6d62cfb08b9e192fbbef` |
| `scripts/verify_portability.py` | `658718729d729afe1cf03df4d66afd9258fc56de8e7e115e104c44bab6114c5a` |
| `scripts/verify_sql_offline.py` | `3e62d89786566c6bd299796f1c7e1eb38433d0caaa7c01ab333e2aa1b5cef089` |
