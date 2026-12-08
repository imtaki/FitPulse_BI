# J90 üzemeltetés

A helyi demóhoz Docker Compose és Python 3.12 szükséges. A Compose-portok csak localhoston érhetők el. A demó megvárja a PostgreSQL, MongoDB és Grafana állapotellenőrzését, alkalmazza a migrációkat, futtatja a J90-et és ellenőrzi a publikált KPI-t, a dashboardot és az adatforrást. Egy friss klónban elegendő:

```bash
./fitpulse demo
```

A [Grafana Operations dashboard](http://localhost:3000/d/fitpulse-operations) a publikált KPI-t, a futtatásokat és a minőségi eltéréseket mutatja. Helyben a Compose alapértelmezett belépése `admin` / `change-me-for-local-use`. A `.env.example` alapján megadhatók helyi jelszavak. A Grafana csak a `reporting` nézetekhez kap olvasási jogosultságot.

## Paraméterek

| Parancs | Forrás és hatás |
| --- | --- |
| `./fitpulse etl --mode fixture` | Verziózott CSV- és USDA-fixture |
| `./fitpulse demo --full` | Előzetesen letöltött CSV-források és élő USDA API. A hozzáférést lásd a [forrásleltárban](source-inventory.md). A teljes és fixture publikációhoz külön adattárház szükséges. |
| `./fitpulse etl --mode incremental [--fixtures]` | Stabil üzleti kulcsokon történő újrafeldolgozás és összevonás. A CSV-fájlokat újraolvassa, az USDA-pillanatképet újra lekéri. A sikeresen publikált Fitbit-hash csak tartalmi változáskor frissül. A `--fixtures` a verziózott forrásokat választja. |
| `--no-publish` | Lefuttatja a teljes ellenőrzést. Megőrzi a forrásokat, az egyeztetést és a naplókat, visszagörgeti a megosztott nyers és adattárházi módosításokat. Sikeres ellenőrzés esetén a futás sikeresként és nem publikáltként jelenik meg. |
| `--food-category`, `--api-max-pages` | USDA lekérdezés. Alapértelmezésben `Fruits` és legfeljebb 2 oldal. |
| `--resume RUN_ID` | A legutóbbi megszakadt vagy sikertelen futtatás, az eredeti paraméterekkel és ugyanazzal a batch-azonosítóval. |
| `./fitpulse etl pdi/jobs/J11_ml.kjb -param:ML_OUTPUT_DIR=...` | Weka-eredmények visszatöltése egy már publikált batch-hez. |

```mermaid
flowchart LR
  Lock["DB-zár és futásazonosító"] --> Csv["J01, J02 mindkét időszak, J03"]
  Csv --> Food["J04 MongoDB, J05 SQL"]
  Food --> Raw["J06–J08 nyers táblák"]
  Raw --> Dwh["J09 dimenziók, J10 tények"]
  Dwh --> Gate{"J12 adatminőség"}
  Gate -->|sikeres és kért| Published["Publikáció és watermark"]
  Gate -->|hiba vagy no-publish| Retain["Napló, karantén és előző publikáció"]
```

A J90 a meglévő SQL-betöltéseket futtatja, a CSV-landing táblákat pedig PostgreSQL `COPY` paranccsal tölti. Az önálló `.kjb` jobok továbbra is futtathatók a Kitchen wrapperen keresztül.

A J01–J05 befejezett lépéseit a folytatás átugorja. Javított, már betöltött forrásokhoz indíts új futást. A J06–J12 közös tranzakcióban fut, amit a J90 csak egyben tud megismételni. Sikertelen betöltéskor a korábbi publikáció és watermark marad érvényben. A CSV és az API forrássorai, az elutasított rekordok és az ellenőrzések futásazonosítóhoz kapcsolva vizsgálhatók. A `J90 run=… batch=…` sor és a konkrét hibajelzés a parancs kimenetén található, a futásállapot és a lépések az `etl.etl_batch` és az `etl.etl_log` táblában.

Kritikus a kötelező forrás vagy tény hiánya, a kulcs-, tartomány-, NULL-, egyediség- vagy SCD2-sértés és az elszámolatlan eltérés. Figyelmeztetés jár az elutasított vagy deduplikált sorért, illetve ha az érkezési idő 24 óránál régebbi. Az eltéréshez és a figyelmeztetéshez a J12 géppel olvasható állapotot, súlyosságot, küszöbértéket és tényleges értéket tárol. A [lineage lekérdezések](../sql/quality/lineage.sql) a publikált sorokat a CSV- vagy MongoDB-forrásig vezetik vissza.

## Ütemezés és helyreállítás

```bash
mkdir -p logs
./fitpulse cron --dry-run
./fitpulse cron
```

A dry-run sorát a saját `crontab -e` táblájába lehet másolni. A példa naponta 03:00-kor fut, a cron gazdagépének időzónájában. A cron környezetében a `PATH` tartalmazza a Docker és a Python elérési helyét. A sor eltávolítása letiltja az időzítést. Az ütemezett fixture futás megvárja a DB-ket, és ugyanazt a J90-et hívja, mint a kézi futtatás. A PostgreSQL munkamenetzár egy második J90-et azonnal elutasít. A cron kimenete a `logs/cron.log` fájlba kerül.

Hiba esetén a futásazonosító alapján vizsgáld a fenti naplót vagy az [ETL dashboardot](http://localhost:3000/d/fitpulse-operations). A függőség helyreállítása után ugyanazokkal a kapcsolókkal és `--resume RUN_ID` megadásával folytatható az utolsó futás. A forrás új verziójához indíts új batch-et. Az `up`, `down`, `demo` és az ütemezett futás megőrzi a Compose-volume-okat.

Szolgáltatáskiesés után futtasd a `./fitpulse up` és `./fitpulse status` parancsot. A publikált köteg az Operations dashboardon ellenőrizhető. USDA-hibánál a J04 megadja az oldalszámot és az HTTP-kódot. Hálózati hiba esetén ellenőrizd a kapcsolatot, írási hibánál a gazdagép ideiglenes könyvtárát és a Docker szabad lemezterületét (`df -h`, `docker system df`). Konténerleállásnál a `docker compose ps -a` és `docker stats --no-stream` segít ellenőrizni az állapotot és az erőforrásokat. A `reset` törli a volume-okat, ezért helyreállításhoz az `up` parancsot használd.

## Elfogadási teszt friss környezetben

A Docker Compose v2 és Python 3.12 mellett a Weka-teszthez Java 21 és Maven szükséges. A Compose többarchitektúrás image-digesteket használ. Egy új klónban az alábbi beállítás külön volume-okat és portokat ad a tesztnek.

~~~bash
export COMPOSE_PROJECT_NAME=fitpulse_acceptance
export POSTGRES_PORT=15432 MONGO_PORT=37017 GRAFANA_PORT=13000
export GRAFANA_ADMIN_PASSWORD=acceptance-local-only
export FITPULSE_DB_BACKEND=compose
docker compose config --quiet
./fitpulse test
mvn -B -f ml/pom.xml org.apache.maven.plugins:maven-dependency-plugin:3.8.1:copy-dependencies
export WEKA_CLASSPATH="$PWD/ml/target/dependency/*"
FITPULSE_TEST_OPERATIONS=1 FITPULSE_TEST_EVIDENCE=1 \
  python3 -m unittest discover -s scripts/tests -p test_operations.py -v
FITPULSE_TEST_GRAFANA_URL="http://127.0.0.1:$GRAFANA_PORT" \
  python3 -m unittest discover -s scripts/tests -p test_grafana.py -v
./fitpulse down
~~~

A teszt szándékosan megszakítja az izolált szolgáltatásokat, és ellenőrzi a visszaállított publikációt. Új hideg futtatáshoz válassz új projektnevet és szabad portokat. Az image-ek és a Maven-függőségek első letöltéséhez hálózat kell. Az offline CI a letöltések után helyi adat-fixture-öket használ.

## Mentés és visszaállítás

A források és az adattárház egyező állapotú mentéséhez szüneteltesd az ütemezést, várd meg az aktív J90 végét, és a mentés közben tartsd futva az adatbázisokat. Az archívumokat védd ugyanúgy, mint a bemeneti adatokat.

~~~bash
umask 077
mkdir -p tmp/backup
docker compose exec -T postgres sh -ec \
  'exec pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"' > tmp/backup/warehouse.dump
docker compose exec -T mongodb sh -ec \
  'exec mongodump --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --db "$1" --archive' \
  sh "${MONGO_DB:-fitpulse}" > tmp/backup/mongo.archive
~~~

Az ellenőrző visszaállításhoz egy működő, elkülönített demókörnyezetet használj. A `demo` előzetesen létrehozza a mentésben hivatkozott PostgreSQL-szerepköröket. Hozz létre egy üres adatbázist, majd hasonlítsd össze a publikáció azonosítóját és a riportok sorszámait a forrással.

~~~bash
export FITPULSE_DB_BACKEND=compose
pdi/psql.sh -v ON_ERROR_STOP=1 -c 'CREATE DATABASE fitpulse_restore_check TEMPLATE template0'
docker compose exec -T postgres sh -ec \
  'exec pg_restore --exit-on-error -U "$POSTGRES_USER" -d fitpulse_restore_check' < tmp/backup/warehouse.dump
pdi/psql.sh -d fitpulse_restore_check -v ON_ERROR_STOP=1 -c \
  'SET ROLE fitpulse_grafana; SELECT batch_id FROM reporting.published_batch; SELECT count(*) FROM reporting.workout;'
docker compose exec -T mongodb sh -ec \
  'exec mongorestore --stopOnError --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --archive --nsFrom "$1.*" --nsTo "fitpulse_restore_check.*"' \
  sh "${MONGO_DB:-fitpulse}" < tmp/backup/mongo.archive
~~~

A Mongo-visszaállítás után ellenőrizd a `raw_food_responses` dokumentumszámát és a publikált batch dokumentumait az eredeti adatbázissal szemben. A Grafana dashboardok és adatforrások a repóból újraprovisionálhatók. A kezelőfelületen létrehozott helyi beállításokhoz a Grafana-volume-ról külön mentés kell.

A helyi időzítés, memóriahasználat, dashboard-tervek és a tesztelt helyreállítás eredményei az [elfogadási jegyzőkönyvben](evidence/FP-070-071.md) olvashatók.
