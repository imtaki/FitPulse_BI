# J90 üzemeltetés

A helyi demóhoz Docker Compose, Bash, jq, xxd, uuidgen, shasum, Java és Pentaho Data Integration 9.4 szükséges. A Compose-portok csak localhoston érhetők el. A demó megvárja a PostgreSQL, MongoDB és Grafana állapotellenőrzését, alkalmazza a migrációkat, futtatja a J90-et és ellenőrzi a publikált KPI-t, a dashboardot és az adatforrást. A Kitchen elérési helyét a `PDI_HOME` adja meg. Alapértéke `pdi/runtime/data-integration`.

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

A Kitchen a J90_master.kjb jobot futtatja. A natív CSV Input és Table Output lépések töltik a stage táblákat. Az USDA-oldalakat a PDI HTTP és MongoDB lépései kezelik. A minőségi kaput és a publikációt a PDI egy JDBC-tranzakcióban hajtja végre. Az önálló `.kjb` jobok továbbra is futtathatók a Kitchen wrapperen keresztül.

A J01–J05 befejezett lépéseit a folytatás átugorja. Javított, már betöltött forrásokhoz indíts új futást. A J06–J12 közös tranzakcióban fut, amit a J90 csak egyben tud megismételni. Sikertelen betöltéskor a korábbi publikáció és watermark marad érvényben. A CSV és az API forrássorai, az elutasított rekordok és az ellenőrzések futásazonosítóhoz kapcsolva vizsgálhatók. A `J90 run=… batch=…` sor és a konkrét hibajelzés a parancs kimenetén található, a futásállapot és a lépések az `etl.etl_batch` és az `etl.etl_log` táblában.

Kritikus a kötelező forrás vagy tény hiánya, a kulcs-, tartomány-, NULL-, egyediség- vagy SCD2-sértés és az elszámolatlan eltérés. Figyelmeztetés jár az elutasított vagy deduplikált sorért, illetve ha az érkezési idő 24 óránál régebbi. Az eltéréshez és a figyelmeztetéshez a J12 géppel olvasható állapotot, súlyosságot, küszöbértéket és tényleges értéket tárol. A [lineage lekérdezések](../sql/quality/lineage.sql) a publikált sorokat a CSV- vagy MongoDB-forrásig vezetik vissza.

## Ütemezés és helyreállítás

```bash
mkdir -p logs
./fitpulse cron --dry-run
./fitpulse cron
```

A dry-run sorát a saját `crontab -e` táblájába lehet másolni. A példa naponta 03:00-kor fut, a cron gazdagépének időzónájában. A cron környezetében a `PATH` tartalmazza a Docker, a Java és a fenti parancssori eszközök elérési helyét. A sor eltávolítása letiltja az időzítést. Az ütemezett fixture futás megvárja a DB-ket, és ugyanazt a J90-et hívja, mint a kézi futtatás. A PostgreSQL munkamenetzár egy második J90-et azonnal elutasít. A cron kimenete a `logs/cron.log` fájlba kerül.

Hiba esetén a futásazonosító alapján vizsgáld a fenti naplót vagy az [ETL dashboardot](http://localhost:3000/d/fitpulse-operations). A függőség helyreállítása után ugyanazokkal a kapcsolókkal és `--resume RUN_ID` megadásával folytatható az utolsó futás. A forrás új verziójához indíts új batch-et. Az `up`, `down`, `demo` és az ütemezett futás megőrzi a Compose-volume-okat.
