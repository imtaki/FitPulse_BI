# FitPulse BI – műszaki és munkafázis-átadás

## M5 Weka-kiértékelés átadása

- Az FP-050–FP-054 exportja, Weka-kiértékelése, anomáliavizsgálata és J11 visszatöltése elkészült. A [futtatási és értékelési szerződés](docs/ml.md) a partíciókat, a modellválasztást és a riportnézeteket is leírja.
- A szintetikus batch Weka 3.8.6 és PostgreSQL 16 elfogadási eredményei az [M5 tesztjegyzőkönyvben](docs/evidence/FP-050-054.md) szerepelnek. Az élő forrású kiértékelés és a közvetlen Pentaho Kitchen-futtatás ellenőrzése nyitott.

## M4 üzemeltetés átadása

- A J90 sorrendje, a J12 publikálási kapu, a cron és a demó az [üzemeltetési útmutatóban](docs/operations.md) szerepelnek. Az automatikus elfogadási forgatókönyv a fixture indulást, a negatív publikálást, az újrafuttatást és az átfedő futtatások zárolását ellenőrzi.

## M3 adattárház átadása

- Az FP-030–FP-036 SQL-implementációja, a J09/J10 jobdefiníció és a szintetikus elfogadási tesztek elkészültek. A futtatási sorrend és a riportnézetek szerződése az [adattárház útmutatójában](docs/warehouse.md) található.
- A 26 helyi teszt és a PostgreSQL 16.16 elfogadási forgatókönyv eredménye a [tesztjegyzőkönyvben](docs/evidence/FP-030-036.md) szerepel. A teljes Pentaho- és forrásfuttatás ellenőrzése nyitott.

## M0 munkafázis átadása

| Mező | Aktuális érték |
| --- | --- |
| Aktuális mérföldkő | M0 Foundation |
| Aktív issue | FP-002 – projekttábla-szinkronizáció és lezárás |
| Utolsó lezárt issue | FP-001 (#2), PR #49, `docs/evidence/FP-001.md` |
| Utolsó ismert jó kiindulás | `47c32d0` – PR #49 összes ellenőrzése zöld |
| Következő függőség szerinti issue | FP-002 befejezése, ezután FP-003 |

### Készült ebben a munkafázisban

- A jóváhagyott specifikáció fájlneve és SHA-256 ellenőrzőösszege rögzítve.
- Magyar README, fejlesztési útmutató, GitHub-governance útmutató és átadási dokumentum.
- Mind a 47 issue kanonikus magyar törzse, teljes függőségi gráfja és kategorizálása.
- Manifestvalidáció, negatív tesztek, dry-run/apply GitHub-eszközök és CI-alapok.

### Blokkolók

- A projekttábla frissítéséhez a tokenből még hiányzik a `project`/`read:project` jogosultság; emiatt FP-002 teljes elfogadási bizonyítéka még nem áll rendelkezésre.
- FP-002 nincs hivatalosan lezárva. A PR #49 és a zöld távoli CI rendelkezésre áll, FP-001 már lezárt.

### Pontos következő lépések

1. `gh auth refresh -h github.com -s project` végrehajtása a projekttáblázathoz szükséges jogosultsághoz.
2. `./scripts/github/bootstrap_github.sh --apply` ismételt futtatása a projekttábla létrehozásához és az idempotencia igazolásához.
3. FP-002 bizonyítékának kiegészítése a projekt URL-lel, majd az issue kontrollált lezárása PR #49-gyel.
4. FP-003 megnyitása: architektúra-, forrás-, metrika- és részletes nyomon követhetőségi szerződések.
5. FP-004 során a macOS CPU-architektúrán ténylegesen ellenőrizni és rögzíteni a PostgreSQL, MongoDB, Grafana, Java, PDI és Weka verziókat.

## Architektúrális döntések

- A manifest 47 issue-ja a kanonikus katalógus; a korábbi három ideiglenes issue-definíciót ez felváltja.
- A Markdown-dokumentáció magyar, a kód és a konfiguráció angol nyelvű.
- A GitHub-issue identitása a rejtett `fitpulse:issue-key` markerhez kötött, nem a módosítható címhez.
- Minden GitHub-módosító eszköz dry-run alapértelmezésű; az alkalmazáshoz `--apply` szükséges.
- Projektlicenc csak külön felhasználói jóváhagyással választható.

## Parancsok

```bash
# Helyi offline ellenőrzés
python3 scripts/validate.py
python3 -m unittest discover -s scripts/tests -v
bash -n scripts/*.sh scripts/github/*.sh

# GitHub-terv, hitelesítés nélkül
./scripts/github/bootstrap_github.sh

# GitHub-szinkronizáció hitelesítés után
./scripts/github/bootstrap_github.sh --apply

# Következő végrehajtható issue és audit
./scripts/github/next_issue.sh
./scripts/github/audit_issues.sh

# Issue-állapot frissítése
./scripts/github/render_management.sh --apply
```

A helyi telepítéshez futtasd a `./fitpulse demo` parancsot. A parancsok részletes listáját a `./fitpulse --help` adja.

## Hitelesítés és adatok

- `.env`: nincs létrehozva; példaértékek a `.env.example` fájlban találhatók.
- Kaggle/API-kulcs: nincs a repóban és nincs szükség rá az offline validációhoz.
- Nyers forrásadat: nincs letöltve vagy commitolva.

## Dokumentációs és demókészültség

| Terület | Állapot |
| --- | --- |
| Specifikáció hivatkozása és ellenőrzőösszege | Kész |
| 47 issue magyar kanonikus törzse | Kész |
| GitHub-publikáció | 47 issue szinkronizálva és hozzárendelve; projekttábla-jogosultság hiányzik |
| Adatcsatorna és adattárház | Fixture-elfogadás dokumentálva; élő forrásellenőrzés nyitott |
| Grafana-dashboardok | Műveleti dashboard elérhető az elfogadási futásban; üzleti dashboardok tervezettek |
| Weka-értékelés | [Szintetikus tesztmetrikák és J11-egyeztetés](docs/evidence/FP-050-054.md); élő adaton nem mérve |
| Ötoldalas végleges dokumentum | Elkészült, 5 oldal; [oldalszám-ellenőrzés](docs/final/page-count.txt) |
| Videóbemutató | [Forgatókönyv elkészült](docs/final/FP-073-video-demo.md); videófelvétel még nincs, személyes bemutató nem szükséges |
| Végleges release-audit | [Eredmények és blokkolók](docs/evidence/FP-073-074.md); kiadásra még nem elfogadott |

<!-- fitpulse:management:start -->
## Issue-állapot

Frissítve (UTC): `2026-11-30 21:20:33`
Repó: `imtaki/FitPulse_BI`

| Kulcs | GitHub | Állapot | Mérföldkő | Prioritás |
| --- | --- | --- | --- | --- |
| FP-001 | [#2](https://github.com/imtaki/FitPulse_BI/issues/2) | Lezárt | M0 Foundation | P0 |
| FP-002 | [#3](https://github.com/imtaki/FitPulse_BI/issues/3) | Nyitott | M0 Foundation | P0 |
| FP-003 | [#4](https://github.com/imtaki/FitPulse_BI/issues/4) | Nyitott | M0 Foundation | P0 |
| FP-004 | [#5](https://github.com/imtaki/FitPulse_BI/issues/5) | Nyitott | M0 Foundation | P0 |
| FP-010 | [#6](https://github.com/imtaki/FitPulse_BI/issues/6) | Nyitott | M1 Platform | P0 |
| FP-011 | [#7](https://github.com/imtaki/FitPulse_BI/issues/7) | Nyitott | M1 Platform | P0 |
| FP-012 | [#8](https://github.com/imtaki/FitPulse_BI/issues/8) | Nyitott | M1 Platform | P0 |
| FP-013 | [#9](https://github.com/imtaki/FitPulse_BI/issues/9) | Nyitott | M1 Platform | P0 |
| FP-014 | [#10](https://github.com/imtaki/FitPulse_BI/issues/10) | Nyitott | M1 Platform | P0 |
| FP-020 | [#11](https://github.com/imtaki/FitPulse_BI/issues/11) | Nyitott | M2 Sources | P0 |
| FP-021 | [#12](https://github.com/imtaki/FitPulse_BI/issues/12) | Nyitott | M2 Sources | P0 |
| FP-022 | [#13](https://github.com/imtaki/FitPulse_BI/issues/13) | Nyitott | M2 Sources | P0 |
| FP-023 | [#14](https://github.com/imtaki/FitPulse_BI/issues/14) | Nyitott | M2 Sources | P0 |
| FP-024 | [#15](https://github.com/imtaki/FitPulse_BI/issues/15) | Nyitott | M2 Sources | P0 |
| FP-025 | [#16](https://github.com/imtaki/FitPulse_BI/issues/16) | Nyitott | M2 Sources | P0 |
| FP-026 | [#17](https://github.com/imtaki/FitPulse_BI/issues/17) | Nyitott | M2 Sources | P0 |
| FP-027 | [#18](https://github.com/imtaki/FitPulse_BI/issues/18) | Nyitott | M2 Sources | P0 |
| FP-028 | [#19](https://github.com/imtaki/FitPulse_BI/issues/19) | Nyitott | M2 Sources | P0 |
| FP-030 | [#20](https://github.com/imtaki/FitPulse_BI/issues/20) | Nyitott | M3 DWH | P0 |
| FP-031 | [#21](https://github.com/imtaki/FitPulse_BI/issues/21) | Nyitott | M3 DWH | P0 |
| FP-032 | [#22](https://github.com/imtaki/FitPulse_BI/issues/22) | Nyitott | M3 DWH | P0 |
| FP-033 | [#23](https://github.com/imtaki/FitPulse_BI/issues/23) | Nyitott | M3 DWH | P0 |
| FP-034 | [#24](https://github.com/imtaki/FitPulse_BI/issues/24) | Nyitott | M3 DWH | P0 |
| FP-035 | [#25](https://github.com/imtaki/FitPulse_BI/issues/25) | Nyitott | M3 DWH | P0 |
| FP-036 | [#26](https://github.com/imtaki/FitPulse_BI/issues/26) | Nyitott | M3 DWH | P0 |
| FP-040 | [#27](https://github.com/imtaki/FitPulse_BI/issues/27) | Nyitott | M4 Operations | P0 |
| FP-041 | [#28](https://github.com/imtaki/FitPulse_BI/issues/28) | Nyitott | M4 Operations | P0 |
| FP-042 | [#29](https://github.com/imtaki/FitPulse_BI/issues/29) | Nyitott | M4 Operations | P0 |
| FP-043 | [#30](https://github.com/imtaki/FitPulse_BI/issues/30) | Nyitott | M4 Operations | P0 |
| FP-050 | [#31](https://github.com/imtaki/FitPulse_BI/issues/31) | Nyitott | M5 ML | P1 |
| FP-051 | [#32](https://github.com/imtaki/FitPulse_BI/issues/32) | Nyitott | M5 ML | P1 |
| FP-052 | [#33](https://github.com/imtaki/FitPulse_BI/issues/33) | Nyitott | M5 ML | P1 |
| FP-053 | [#34](https://github.com/imtaki/FitPulse_BI/issues/34) | Nyitott | M5 ML | P1 |
| FP-054 | [#35](https://github.com/imtaki/FitPulse_BI/issues/35) | Nyitott | M5 ML | P1 |
| FP-060 | [#36](https://github.com/imtaki/FitPulse_BI/issues/36) | Nyitott | M6 BI | P0 |
| FP-061 | [#37](https://github.com/imtaki/FitPulse_BI/issues/37) | Nyitott | M6 BI | P0 |
| FP-062 | [#38](https://github.com/imtaki/FitPulse_BI/issues/38) | Nyitott | M6 BI | P0 |
| FP-063 | [#39](https://github.com/imtaki/FitPulse_BI/issues/39) | Nyitott | M6 BI | P0 |
| FP-064 | [#40](https://github.com/imtaki/FitPulse_BI/issues/40) | Nyitott | M6 BI | P0 |
| FP-065 | [#41](https://github.com/imtaki/FitPulse_BI/issues/41) | Nyitott | M6 BI | P0 |
| FP-066 | [#42](https://github.com/imtaki/FitPulse_BI/issues/42) | Nyitott | M6 BI | P1 |
| FP-067 | [#43](https://github.com/imtaki/FitPulse_BI/issues/43) | Nyitott | M6 BI | P0 |
| FP-070 | [#44](https://github.com/imtaki/FitPulse_BI/issues/44) | Nyitott | M7 Release | P0 |
| FP-071 | [#45](https://github.com/imtaki/FitPulse_BI/issues/45) | Nyitott | M7 Release | P1 |
| FP-072 | [#46](https://github.com/imtaki/FitPulse_BI/issues/46) | Nyitott | M7 Release | P0 |
| FP-073 | [#47](https://github.com/imtaki/FitPulse_BI/issues/47) | Nyitott | M7 Release | P0 |
| FP-074 | [#48](https://github.com/imtaki/FitPulse_BI/issues/48) | Nyitott | M7 Release | P0 |

Az állapottáblázat a kézzel rögzített blokkolókat és döntéseket nem írja felül.
<!-- fitpulse:management:end -->
