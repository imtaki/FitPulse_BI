# Source inventory and fixture contract (FP-020)

| Source | Canonical URL | Source files | License status | Retrieval |
| --- | --- | --- | --- | --- |
| Gym members exercise | `https://www.kaggle.com/datasets/valakhorasani/gym-members-exercise-dataset` | `gym_members_exercise_tracking.csv` | Kaggle page does not provide a verified redistribution grant in the checked material. Treat the full download as restricted until its owner license is verified. | `KAGGLE_USERNAME` and `KAGGLE_KEY`, or place the CSV under `data/raw/gym/`. |
| Fitbit / Fitabase | `https://www.kaggle.com/datasets/arashnic/fitbit` | Two date-period exports, daily activity, sleep, heartrate, weight | Dataset page describes CC0. Keep raw copies local and retain the dataset attribution and retrieval manifest. | Kaggle credentials or manual placement under `data/raw/fitbit/<period>/`. |
| Exercise catalog | `https://www.kaggle.com/datasets/niharika41298/gym-exercise-data` | `megaGymDataset.csv` | Kaggle page does not provide a verified redistribution grant in the checked material. Treat the full download as restricted until its owner license is verified. | Kaggle credentials or manual placement under `data/raw/exercise/`. |
| USDA FoodData Central | `https://api.nal.usda.gov/fdc/v1/foods/search` | Paginated JSON responses | Public domain / CC0 per USDA FDC terms. API key is supplied through `.env`, never embedded in PDI XML. | `USDA_API_KEY` and the J04 job. |

Raw source directories `data/raw/` and `data/full/` are ignored. Only the small synthetic files in `data/samples/` are intended for CI. `scripts/acquire_sources.sh` validates fixture headers offline and verifies source schemas and SHA-256 values after acquisition. Do not treat the Gym or exercise downloads as redistributable until a license is verified from the dataset owner.

## Fixture data dictionary

`gym_members_exercise.csv` covers a valid row, missing gender, negative calories, invalid BPM, and a duplicate. Fitbit activity fixtures cover two periods and overlap, sleep covers a valid and impossible duration, heart rate has multiple samples per date, and weight covers duplicate timestamps. The exercise catalog covers whitespace/case duplicates and a blank title. Food JSON fixtures cover two pages, a missing nutrient value, and malformed JSON.

## Futtatás és ellenőrzés

A sorszámozott migrációkat sorrendben futtasd PostgreSQL 16 adatbázison.
Hozz létre egy futást az `etl.etl_batch` táblában, és add meg az azonosítóját a
`-param:BATCH_ID=<id>` argumentumban. A J01–J03 jobokat a `./fitpulse etl`
paranccsal indítsd, alapértelmezésben a repó fixture-jeivel. A teljes állományhoz
állítsd be a `-param:USE_FIXTURES=false` paramétert. J02 esetén külön indítsd el
a `-param:SOURCE_PERIOD=period1` és a `-param:SOURCE_PERIOD=period2` futást.
A loader egyezteti a fejlécet és a sorszámot, a fájl SHA-256 értékét pedig a
stage sorokban és az `etl.source_file` táblában rögzíti. A Fitbit
watermark forrásentitásonként és időszakonként a feldolgozott fájl hash-e.
Az első teljes Fitbit-exportban nincs napi alvás-összesítő, ezért onnan nulla
napi alvássor kerül a stage-be.

A J06–J08 az adott batch stage sorait tisztítja. A későbbi Fitbit időszak
elsőbbséget élvez, azonos időszakban a nagyobb batch ID nyer. A súlymérések
időbélyegét UTC-ként értelmezzük. A J04 és J05 futtatásához `mongosh` és
`psql` szükséges. A J04 a nyers JSON-t MongoDB-ben tárolja. A J05 ugyanazon
batch sikeres dokumentumait olvassa és a PostgreSQL-ben lapítja. A tápanyag
forrás szerinti mértékegysége nagybetűs formában marad meg, a hiányzó érték
SQL NULL. Az API-fixture mód két helyi oldalt használ és nem igényel kulcsot.

A `./fitpulse test` az offline ellenőrzéseket futtatja. A CI külön ellenőrzi
a migrációkat PostgreSQL 16-on és a tisztítási eredményeket szintetikus
adatokkal izolált PostgreSQL-környezetben.
