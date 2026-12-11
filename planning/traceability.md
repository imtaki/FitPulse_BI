# Specifikáció–issue–bizonyíték nyomon követhetőség

Ez az M0 szintű mátrix a teljes szállítás fő követelményeit köti az issue-khoz. Az FP-003 bővíti forrás-, metrika- és architektúraszerződésekkel; az FP-074 végzi a végső, tételes auditot. A „Tervezett” státusz nem jelent implementált képességet.

| Követelményterület | Elsődleges issue-k | Implementációs vagy bizonyítéki hely | Állapot |
| --- | --- | --- | --- |
| Repóalap, jóváhagyott specifikáció, titok- és adatkizárás | FP-001 | `README.md`, `CONTRIBUTING.md`, `.gitignore`, `docs/specification.md`, `docs/evidence/FP-001.md` | Lezárt #2; PR #49; zöld CI |
| 47 issue, címkék, mérföldkövek, projekt és életciklus | FP-002 | `planning/`, `scripts/github/`, `docs/github-governance.md`, `docs/evidence/FP-002.md` | Issue-k szinkronizálva és hozzárendelve; projekttábla-jogosultság szükséges |
| Architektúra, forrásszerződések, metrikák és analitikai korlátok | FP-003 | `docs/architecture.md`, részletes `planning/traceability.md` | Folyamatban |
| Rögzített és macOS-on ellenőrzött PDI/Java/Weka toolchain | FP-004 | `docs/adr/001-toolchain-and-platform.md` | Folyamatban (ADR kész, helyi telepítés szükséges) |
| PostgreSQL, MongoDB és Grafana Compose-alap | FP-010 | `compose.yaml`, perzisztencia- és healthcheck-bizonyíték | Folyamatban (`compose.yaml` létrehozva) |
| Stage/raw/dwh/etl sémák, szerepkörök és metaadatok | FP-011 | `sql/migrations/`, jogosultsági és migrációs tesztek | Folyamatban (`001`, `002` migrációk létrehozva) |
| Eredeti API-JSON és request-lineage MongoDB-ben | FP-012 | `mongo/init/`, index- és jogosultsági tesztek | Folyamatban (`01_init_collections.js` létrehozva) |
| Kitchen/Pan futtatás és külső konfiguráció | FP-013 | `pdi/`, runtime-wrapperek és smoke-naplók | Folyamatban (`run_kitchen.sh`, `run_pan.sh`, smoke XML-ek) |
| Biztonságos operatóri belépési pont | FP-014, FP-043 | `fitpulse`, `scripts/`, hiba- és demónaplók | Folyamatban (`./fitpulse` létrehozva) |
| Négy forrás, licencek, hashek és offline fixture-ök | FP-020 | `docs/source-inventory.md`, `data/samples/`, `scripts/acquire_sources.sh` | Folyamatban (leltár, fixture-ök, dry-run kész) |
| Gym CSV stage és tisztítás | FP-021, FP-025 | `J01`, `J06`, `sql/migrations/003..004`, `sql/etl/raw_cleaning.sql` | Folyamatban (XML és SQL kész) |
| Kétidőszakos, inkrementális Fitbit-betöltés | FP-022, FP-026 | `J02`, `J07`, `sql/migrations/003..004`, `sql/etl/raw_cleaning.sql` | Folyamatban (XML és SQL kész) |
| Gyakorlatkatalógus stage és normalizálás | FP-023, FP-027 | `J03`, `J08`, `sql/migrations/003..004`, `sql/etl/raw_cleaning.sql` | Folyamatban (XML és SQL kész) |
| Parametrizált, lapozó és hibakezelő élelmiszer-API | FP-024 | `J04`, `T04`, Mongo audit | Folyamatban (XML kész) |
| MongoDB → raw nutriciós lapítás | FP-028 | `J05`, `T05`, `raw.food_nutrition` | Folyamatban (XML és tábla kész) |
| Dátum és konformált demográfiai dimenziók | FP-030 | `sql/migrations/006_dwh_dimensions.sql`, J09 | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Fitbit SCD Type 2 profiltörténet | FP-031 | J09, `dwh.dim_user_profile_scd` | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Workout/exercise/food/model dimenziók | FP-032 | `sql/migrations/006_dwh_dimensions.sql`, J09 | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Workout tény | FP-033 | J10, `dwh.fact_workout` | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Aktivitás, alvás, pulzus és súly tények | FP-034 | J10, Fitbit-ténytáblák és egyeztetés | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Független nutriciós és aktivitási profilok | FP-035 | J10, `reporting.nutrient_profile`, `reporting.activity_profile` | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| Indexelt, read-only riportszerződések | FP-036 | `sql/migrations/008_reporting.sql` | [Szintetikus SQL-ellenőrzés kész](../docs/evidence/FP-030-036.md) |
| J90 mesterjob és kontrollált paraméterek | FP-040 | `pdi/jobs/J90_master.kjb`, futtatási metaadatok és újraindítás | [Fixture-ellenőrzés](../docs/evidence/FP-040-043.md) |
| Adatminőségi kapu és utolsó jó batch védelme | FP-041 | J12, `etl_log`, negatív publikációs teszt | [Fixture-ellenőrzés](../docs/evidence/FP-040-043.md) |
| Végigvezethető lineage, egyeztetés és idempotencia | FP-042 | J12 egyeztetés és `sql/quality/lineage.sql` | [Fixture-ellenőrzés](../docs/evidence/FP-040-043.md) |
| Cron és egyparancsos demó | FP-043 | `./fitpulse cron --dry-run` és `./fitpulse demo` | [Fixture-ellenőrzés](../docs/evidence/FP-040-043.md) |
| Szivárgásmentes Weka-adat és rögzített split | FP-050 | Feature dictionary, split manifest és adathash | [Weka és PostgreSQL fixture-ellenőrzés](../docs/evidence/FP-050-054.md) |
| Kalóriaregresszió baseline-nal | FP-051 | Valós Weka-kimenet, RMSE/MAE és reziduumok | [Weka és PostgreSQL fixture-ellenőrzés](../docs/evidence/FP-050-054.md) |
| Edzettségiosztályozás osztálytudatos értékeléssel | FP-052 | Valós Weka-kimenet és konfúziós mátrix | [Weka és PostgreSQL fixture-ellenőrzés](../docs/evidence/FP-050-054.md) |
| Workout/pulzus anomáliajelzés | FP-053 | Szabály-/modellverzió, okkód és fixture-eredmények | [Weka és PostgreSQL fixture-ellenőrzés](../docs/evidence/FP-050-054.md) |
| Modellek és anomáliák visszatöltése | FP-054 | J11, stabil kulcsok és reload-egyeztetés | [Weka és PostgreSQL fixture-ellenőrzés](../docs/evidence/FP-050-054.md) |
| Közös Grafana UX és automatikus provisioning | FP-060 | `grafana/provisioning/`, változó- és jogosultságtesztek | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Vezetői KPI-dashboard | FP-061 | Dashboard JSON és KPI-egyeztetés | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Edzésteljesítmény-riport | FP-062 | Szűrők, rendezés, drill-down és SQL-egyeztetés | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Aktivitás–alvás riport | FP-063 | Grain- és hiányzóalvástesztek, dashboard JSON | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Testösszetétel és SCD2 riport | FP-064 | Történeti profil- és határeset-bizonyíték | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Nutriciós és független aktivitási riport | FP-065 | Látható korlátozás és nutrient-coverage ellenőrzés | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Modell- és anomáliariport | FP-066 | Split- és metrikaegyeztetés, drill-down | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| ETL-monitorozás és minőségi drill-down | FP-067 | Sikeres/hibás run, severity és published-batch panelek | [Riportok és elfogadási tesztek](../docs/dashboards.md) |
| Offline end-to-end CI | FP-070 | `.github/workflows/`, negatív és ismételt futtatási bizonyíték | Tervezett |
| Reprodukálhatóság, biztonság, recovery és teljesítmény | FP-071 | Hardening checklist és recovery-bizonyíték | Tervezett |
| Legfeljebb ötoldalas leadandó | FP-072 | `docs/final/fitpulse-submission.md`, `docs/final/fitpulse-submission.pdf`, `docs/final/page-count.txt` | Kész, 5 oldal; csak szintetikus eredmények |
| Rögzített videóbemutató (személyes alkalom nélkül) | FP-073 | `docs/final/FP-073-video-demo.md` | Forgatókönyv kész; felvétel UI-engedély és futó Docker nélkül blokkolt |
| Végleges specifikáció- és release-audit | FP-074 | `docs/evidence/FP-073-074.md` | Audit rögzítve; kiadási elfogadás blokkolt a felsorolt hiányok miatt |
