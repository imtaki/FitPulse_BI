# Jóváhagyott specifikáció

## Elsődleges dokumentum

| Dokumentum | Fájl | SHA-256 |
| --- | --- | --- |
| Jóváhagyott magyar feladatspecifikáció | `FitPulse_BI_specifikacio.docx` | `5dc6b0967aea93344b0283f0ef767c3b678e272d6b78260807dbe46496429719` |

Az ellenőrzőösszeg macOS/Linux környezetben ellenőrizhető:

```bash
shasum -a 256 FitPulse_BI_specifikacio.docx
```

A specifikáció jóváhagyott jelentése nem módosítható dokumentumátírás útján. Ha oktatói pontosítás szükséges, azt külön, dátumozott döntésként kell rögzíteni a `MANAGEMENT.md` fájlban és az FP-003 architektúradokumentumaiban.

## Kötelező értelmezési korlátok

- A négy logikai forrás: Gym CSV, két időszak Fitbit CSV-adatai, gyakorlatkatalógus CSV és élelmiszer REST/JSON API.
- A Gym- és Fitbit-populációk nem azonos személyeket fednek le.
- Az élelmiszer-összetétel nem felhasználói fogyasztási adat.
- A futtatás helyi Docker Compose környezet; ETL-re PDI, elemzésre Weka, riportokra Grafana használandó.

## Nyílt pontosítások

Az FP-003/FP-020 során rögzítendők a végleges forrás-URL-ek, pontos fájlnevek, letöltési dátumok, licencek, forráshashek és oszlopszerződések. Ezek jóváhagyása előtt sem forráslicenc, sem tényleges adatlekérés sikere nem állítható.
