# FitPulse BI

[![CI](https://github.com/imtaki/FitPulse_BI/actions/workflows/ci.yml/badge.svg)](https://github.com/imtaki/FitPulse_BI/actions/workflows/ci.yml)
[![Offline integration](https://github.com/imtaki/FitPulse_BI/actions/workflows/integration.yml/badge.svg)](https://github.com/imtaki/FitPulse_BI/actions/workflows/integration.yml)

A FitPulse BI a BME VIK Üzleti Intelligencia (2026 ősz) tárgy házi feladata. A rendszer edzés-, napi aktivitás-, alvás-, testösszetétel-, gyakorlatkatalógus- és élelmiszer-összetételi adatok integrálásával támogatja az elemzéseket és az adatvezérelt következtetéseket.

> **Aktuális állapot:** a forrásbetöltés, az M3 adattárház és a publikált batchre szűrt SQL-riportnézetek elérhetők. A futtatási sorrendet, a riportok szerződését és az elfogadási teszteket az [adattárház útmutatója](docs/warehouse.md) tartalmazza.

## Célkitűzés

A tervezett rendszer négy logikai adatforrást dolgoz fel:

1. Gym Members Exercise adatok CSV-ből;
2. két gyűjtési időszak Fitbit CSV-adatai;
3. gyakorlatkatalógus CSV-ből;
4. élelmiszer-összetételi adatok parametrizált REST/JSON API-ból.

A célarchitektúra Pentaho Data Integrationtal tölti a PostgreSQL `stage`, `raw`, `dwh` és `etl` sémáit, MongoDB-ben őrzi az eredeti API-válaszokat, Grafana-riportokat szolgál ki, valamint Weka-val készít regressziós, osztályozási és anomáliafelderítési elemzéseket.

A Gym- és Fitbit-adatok különböző személyeket írnak le, ezért közöttük személyazonosító alapú összekapcsolás nem megengedett. Az élelmiszer-API összetételi adatot szolgáltat, nem a vizsgált felhasználók tényleges táplálkozását; ebből személyszintű vagy ok-okozati következtetés nem vonható le.

## Jóváhagyott alapok

- [Specifikáció és ellenőrzőösszeg](docs/specification.md)
- [Követelmény–issue nyomon követhetőség](planning/traceability.md)
- [Folyamatos műszaki átadás](MANAGEMENT.md)
- [Fejlesztési útmutató](CONTRIBUTING.md)

A specifikáció jelentése nem módosítható implicit módon. A teljes 47 elemű issue-katalógus a `planning/issues/manifest.json` fájlban, a magyar kanonikus issue-törzsek pedig a `planning/issues/bodies/` könyvtárban találhatók.

## Repószerkezet

| Útvonal | Szerep |
| --- | --- |
| `planning/` | Issue-manifest, mérföldkövek, címkék és nyomon követhetőség |
| `scripts/github/` | GitHub-szinkronizáció, audit és issue-életciklus |
| `scripts/tests/` | Offline és integrációs elfogadási tesztek |
| `docs/evidence/` | Tisztított, titkokat nem tartalmazó elfogadási bizonyítékok |
| `docs/final/` | A későbbi, legfeljebb ötoldalas leadandó forrása |
| `pdi/`, `sql/`, `mongo/`, `grafana/`, `ml/` | A későbbi platform- és funkcióissue-k célhelyei |

## Előfeltételek

A jelenlegi validációhoz:

- Python 3.12 vagy újabb;
- Bash 3.2 vagy újabb;
- `git`.

A GitHub-szinkronizációhoz továbbá:

- GitHub CLI (`gh`) és `jq`;
- megfelelő jogosultságú, `gh auth login` paranccsal beállított hitelesítés;
- a projekttábla kezeléséhez `project` jogosultság.

A demóhoz Docker Compose v2 szükséges. A Weka-elfogadási teszt Java 21-et és Mavent használ. A helyi beállítást és a konténerverziókat a [futtatási környezet ADR-je](docs/adr/001-toolchain-and-platform.md) és az [üzemeltetési útmutató](docs/operations.md) rögzíti.

## Helyi demó

A PostgreSQL, MongoDB és Grafana indításához, a migrációkhoz és a fixture betöltéséhez futtasd a `./fitpulse demo` parancsot. A paramétereket, az ütemezést és a helyreállítást a [J90 üzemeltetési útmutató](docs/operations.md) írja le.

A Grafana kezdőlapja a vezetői áttekintés. A FitPulse mappában mind a hét riport automatikusan megjelenik. A mérőszámok, szűrők és részlethivatkozások szerződését a [dashboard-útmutató](docs/dashboards.md) tartalmazza.

Publikált batch Weka-kiértékeléséhez a `./fitpulse ml`, a kimenet visszatöltéséhez a `pdi/jobs/J11_ml.kjb` használható. A futtatási lépéseket, a jellemzőszótárt és a riportnézeteket az [ML-útmutató](docs/ml.md) tartalmazza.

## Ellenőrzés

```bash
./fitpulse test
docker compose config --quiet
```

Az offline GitHub Actions ellenőrzi a migrációkat, a szintetikus forrásoktól a Grafana-riportokig tartó feldolgozást, a Weka-visszatöltést és a helyreállítást. A helyi reprodukció parancsai az [üzemeltetési útmutatóban](docs/operations.md) találhatók. A külön [USDA smoke workflow](https://github.com/imtaki/FitPulse_BI/actions/workflows/live-source.yml) kézzel indítható az alapértelmezett ágon beállított API-kulccsal.

## GitHub-beállítás

Minden módosító parancs alapértelmezetten csak tervet ír ki. A tényleges végrehajtáshoz külön `--apply` kapcsoló szükséges.

```bash
# Hitelesítés és tényleges módosítás nélküli ellenőrzés
./scripts/github/bootstrap_github.sh

# Címkék, mérföldkövek, mind a 47 issue és a projekttábla szinkronizációja
./scripts/github/bootstrap_github.sh --apply

# A legmagasabb prioritású, lezárt függőségekkel rendelkező nyitott issue
./scripts/github/next_issue.sh

# Hiányzó, duplikált vagy hibásan kategorizált issue-k auditja
./scripts/github/audit_issues.sh
```

A szinkronizáció rejtett `fitpulse:issue-key` alapján azonosítja az issue-kat, ezért a cím átnevezése nem okoz duplikációt. A függőségeket két menetben alakítja valódi GitHub-hivatkozásokká. A szkriptek sosem zárnak le automatikusan issue-t.

Részletes működés: [GitHub governance](docs/github-governance.md).

## Adatok, titkok és licenc

A `.env`, API-kulcsok, Kaggle-letöltések, korlátozottan terjeszthető nyers adatok, naplók, generált modellek és lokális eszközállapotok nem kerülhetnek verziókezelés alá. A repóban csak kicsi, szintetikus vagy szabadon terjeszthető tesztadat használható. A projektlicenc külön jóváhagyásig nincs kiválasztva; az adatforrások licencei ettől függetlenül az FP-020 során dokumentálandók.
