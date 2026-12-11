# Grafana riportok

A `./fitpulse demo` alkalmazza a migrációkat, publikál egy fixture köteget és ellenőrzi a Grafana adatforrást. Az [áttekintés](http://localhost:3000/d/fitpulse-overview) a FitPulse kezdőlapja. A dashboard JSON-ok a `grafana/dashboards/` könyvtárból automatikusan a **FitPulse** mappába kerülnek. A PostgreSQL-adatforrás a `fitpulse_grafana` bejelentkezést használja a `fitpulse_reporting` olvasási jogosultságaival.

| Riport | Adatszerződés | Szűrés és részletezés |
| --- | --- | --- |
| Áttekintés | `reporting.kpi`, `published_batch`, `csv_ingestion`, `etl_run`, `ml_run_status` | A KPI-kártyák a legutóbbi publikált köteget összegzik. A napi Fitbit-grafikonok a választott dátumtartományban mért napokat mutatják. A publikációs panelen a betöltött nem üres CSV-k és a beolvasott CSV-sorok száma is látható. |
| Edzésteljesítmény | `reporting.workout` | Korcsoport, nem, típus, tapasztalat, dátum és dátum nélküli megfigyelések. Az összesítő típusszűrőt, a részletsor a természetes edzéskulcsot adja tovább. |
| Aktivitás és alvás | `reporting.fitbit_day` | Dátum, periódus, felhasználó, aktivitássáv és BMI. A napi sor a felhasználó és a nap együttes kulcsára nyílik. |
| Testösszetétel | `reporting.fitbit_profile`, `fitbit_weight`, `fitbit_day` | A zárónaphoz érvényes SCD2-profil, a tartományban átfedő verziók és a megfigyelt súly. A profilkulcs és a felhasználó közösen szűri a kapcsolt méréseket. |
| Tápanyag és aktivitás | `reporting.food_snapshot`, `activity_profile` | Közös dátum, külön USDA-kategória, lekérdezés és tápanyag/mértékegység, illetve Fitbit-aktivitássáv. A két panelcsoport független. |
| Modell és anomália | `reporting.ml_run_status`, `ml_metric`, `ml_prediction`, `ml_anomaly`, `ml_source_observation` | A futás, a modellverzió és a `test` vagy `train_cv` partíció választja az értékelési sorokat. A forráshivatkozás a futás eredeti kötegét és természetes kulcsát használja. |
| Üzemeltetés | `reporting.etl_run`, `etl_log`, `etl_reconciliation`, `etl_watermark`, `etl_api_audit` | Időintervallum, köteg, DQ súlyosság és állapot. A legutóbbi kísérlet, a publikáció és az aktuális watermark pillanatképek. A futtatási link a köteg DQ-naplójára szűr. |

A választott többértékű szűrők PostgreSQL `sqlstring` formátumban érkeznek. Az **All** egy külön jelölővel kerüli meg a megfelelő dimenziószűrőt. A közös navigáció megtartja az időtartományt és a céloldalon ismert változókat. A táblázat fejlécére kattintva az előszűrt eredmény rendezhető. A részlettáblák lekérdezési korlátja 500 sor, a futtatásoké 200 sor. A szerveroldali sorrend a panel SQL-jében látható.

## Mértékegységek, idő és hiányzó értékek

- A forrásidő és a Grafana időzónája UTC. A forrásriportok kezdő időtartománya 2016-tól a jelenig tart, az üzemeltetésé hét nap. A raktári pillanatképek saját köteghez tartoznak.
- A Gym forrás dátum nélküli edzéseit a külön kapcsoló kezeli. Az edzésidő perc, az energia kcal, a pulzus BPM. Az átlagolás a rendelkezésre álló edzésmegfigyeléseket használja. Az `Unknown` szegmensek választhatók.
- A Fitbit aktivitási naphoz a meglévő kanonikus felhasználó/nap kapcsolat adja a forrásokat. Az aktivitás–alvás riport az azonos forrásidőszakból érkező alvást és pulzust számítja a közös lefedettségbe. Az eltérő periódus számon tartható a részlettáblában, közös mérési értéke üres marad.
- A testösszetétel pillanatképe a kiválasztott zárónap utolsó UTC-pillanatának profilját mutatja. A trend mért súlymegfigyelések napi átlaga kg-ban. A BMI-kategóriát az adattárház határai adják, a magasság és demográfia hiánya megmarad.
- A tápanyag mennyiségét tápanyag és egység szerint kell értelmezni. A lefedettség nevezője a szűrt kategória és kérés összes élelmiszere, számlálója a közölt értékkel rendelkező élelmiszerek darabszáma. A 0 közölt érték. Az üres mező hiányt jelez. A dashboard élelmiszer-összetételt és önálló Fitbit-aktivitást mutat.
- A Weka keresztvalidációs és tesztértékei külön partíciók. A metrikatáblában minden választott modell szerepelhet. A regressziós grafikonok alapból a CV alapján kiválasztott modellhez tartoznak, egy modellre szűrve a konkrét modell értékei láthatók. Az anomália a futáshoz kötött vizsgálati jelzés, a partíciókapcsoló a felügyelt kiértékelést vezérli.

## Ellenőrzési lista

- Friss provisioning után mind a hét dashboard a FitPulse mappában van, az Áttekintésből elérhető. A PostgreSQL olvasási próba sikeres, az írási próba jogosultsági hibát ad.
- Próbálj egy értéket, több értéket, All-t és találat nélküli szűrést. A numerikus hiányzó érték üres vagy gondolatjel. Az explicit 0 megmarad. A típusok és egységek megfelelnek a forrásnak.
- Próbálj rendezni egy edzés- és aktivitástáblát. A részlethivatkozás után ellenőrizd az időtartományt, az átadott szűrőt és a célrekord kulcsát.
- Ellenőrizd egy régi profil zárónapi verzióját, az USDA mértékegységet és lefedettséget, valamint azonos futásnál a teszt és a tanító CV eltérő sorait.
- Jeleníts meg egy sikertelen köteget a DQ-naplóban. A várt és tényleges érték a kiválasztott futáshoz tartozik, az aktuális sikeres publikáció külön látható.

A [dashboard SQL-teszt](../scripts/tests/test_dashboard_sql.py) a szűrők eredményét, a [Grafana API-teszt](../scripts/tests/test_grafana.py) a panellekérdezéseket és a jogosultságokat ellenőrzi. A [Grafana adathivatkozás-dokumentáció](https://grafana.com/docs/grafana/latest/visualizations/panels-visualizations/configure-data-links/) írja le az idő- és változóparamétereket.
