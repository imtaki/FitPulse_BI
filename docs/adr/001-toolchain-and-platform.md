# ADR-001: Futtatási környezet, verziók és macOS arm64 platformdöntések (FP-004)

## Státusz
Elfogadva (verzióterv rögzítve; a helyi Java/PDI/Weka telepítés és smoke-teszt még hátravan).

## Kontextus
A FitPulse BI rendszer macOS `arm64` (Apple Silicon, macOS 26.3.1) környezetben készül és kerül bemutatásra. A megbízható indítás érdekében rögzíteni kell a konténerképek és a Java/PDI/Weka futtatók verzióit, valamint az esetleges emulációs/architektúra-korlátokat.

## Döntés – Rögzített verziók

| Komponens | Választott verzió | Architektúra / futtatás | Megjegyzés |
| --- | --- | --- | --- |
| PostgreSQL | `postgres:16-alpine` | Natív `linux/arm64` Docker | Stage, raw, dwh, etl sémák |
| MongoDB | `mongo:7.0` | Natív `linux/arm64` Docker | Nyers API JSON és lineage |
| Grafana | `grafana/grafana:11.3.0` | Natív `linux/arm64` Docker | Read-only dashboardok |
| Java (JDK) | Temurin / OpenJDK 11 (LTS) | `arm64` (vagy `x64` Rosetta 2 alatt PDI-hez) | PDI 9.x Java 11-et igényel |
| Pentaho Data Integration (PDI) | 9.4.0.0-343 (CE) | Lokális / konténer (`linux/amd64` vagy Rosetta 2) | Kitchen/Pan CLI; nagy bináris nem kerül a repóba |
| Weka | 3.8.6 | Natív `arm64` Java 11+ | CLI és GUI elemzéshez |

## Platformkorlátok és megkerülő megoldások
- **PDI `arm64` kompatibilitás:** A PDI 9.x natív SWT/könyvtárai `x86_64` architektúrára készültek. Apple Siliconon a Kitchen/Pan CLI futtatásához `linux/amd64` Docker-alap vagy Rosetta 2 + `x64` JDK 11 ajánlott.
- **Memóriakövetelmény:** Docker Desktop számára legalább 4 GB RAM, a PDI JVM számára `-Xmx2048m`, a Weka CLI számára `-Xmx1024m` javasolt.
- **Helyi állapot (2026-12-03):** `docker` elérhető (`/usr/local/bin/docker`), azonban a `java` stubon kívül aktív Java Runtime, `kitchen.sh`, `pan.sh` és `weka` még nincs telepítve a gépen.

## Frissítési eljárás
- Konténerverziók frissítése kizárólag a `compose.yaml` (FP-010) explicit tag-módosításával történik; `latest` tag használata tilos.
