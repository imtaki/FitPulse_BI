# M3 adattárház

A migrációkat növekvő számsorrendben kell alkalmazni. A [forrásbetöltés](source-inventory.md) után ugyanazzal a futó batch-azonosítóval indítsd a dimenzió- és a ténybetöltést.

```bash
./fitpulse etl pdi/jobs/J09_dimensions.kjb -param:BATCH_ID="$BATCH_ID"
./fitpulse etl pdi/jobs/J10_facts.kjb -param:BATCH_ID="$BATCH_ID"
```

A J09 és J10 az adott futó batchre megismételhető. A J10 újraépíti ennek a batchnek a tényeit a már elkészült nyers adatokból és dimenziókból. A Gym és a Fitbit pillanatképe tartalmazza az adott futásig elfogadott nyers adatokat a természetes kulcsonkénti nyertes rekorddal. A Fitbit batchenkénti profilintervallumai megőrzik az akkori értelmezést. Az USDA-pillanatkép a batchben rögzített API-lapokat tartalmazza. A korábbi nyers élelmiszerek visszatöltésénél a migráció a megőrzött API-lap lekérési idejét használja, ennek hiányában a nyers betöltés idejét. A publikálás a J90-be épített [J12 minőségi kapu](operations.md) feladata.

## Dimenziók és idő

- A naptár a legkorábbi és legkésőbbi forrásdátum teljes naptári évét, valamint a köztes éveket fedi le. Az ismert dátum kulcsa `YYYYMMDD`. A Gym-adatbázis edzéssorai dátum nélküliek, ezért a `0` dátumkulcsot kapják.
- Az életkori sávok 10–17, 18–24, 25–34, 35–44 és 45–120 év. A BMI alsó kategóriahatárai 18,5, 25 és 30 kg/m². A Fitbit aktivitássávok 0–4 999, 5 000–9 999 és legalább 10 000 napi lépést jelentenek. Ezek lépésszám szerinti riportcsoportok.
- Az azonos jelentésű nemet jelölő címkék közös dimenziótagra kerülnek, például `F` és `Female`. A hiányzó kategória `Unknown`. A Gym napi lépéssávja `Not applicable`.
- A Fitbit-profil követett attribútumai a súly és a forrásban közölt BMI. Azonos, egymást követő értékek egy verziót alkotnak, a hiányzó BMI pedig ismeretlen marad. A Fitbit azonosító mindkét gyűjtési időszakban ugyanahhoz a forráspopulációhoz tartozik. A magasság, nem és kor Fitbit-lefedettsége hiányzik.
- A profil érvényessége a `[valid_from, valid_to)` intervallum. A nyitott vég jelöli az aktuális verziót. A napi Fitbit-tények feloldási ideje az eseménynap kezdete UTC-ben, a súlyméréseké a mért időpont. Az első mérés előtti tények ismeretlen profilhoz tartoznak.
- A Gym megfigyelései edzéstípust adnak meg. A gyakorlat csak konkrét nyers edzéskulcsra és dokumentált bizonyítékra rögzített `dwh.gym_exercise_mapping` bejegyzésből oldható fel. A kezdő leképezési készlet üres.
- A `dim_food` dimenzió az FDC ID, a leírás és a kategória kombinációját verziózza. Az azonos leírás stabil kulcsot kap, a korábbi pillanatkép a korábbi leíró kulcsát őrzi.
- A J11 a `dwh.register_model` függvénnyel kap stabil kulcsot az algoritmus, a konfiguráció, az adathalmazhash, a seed és a verzió alapján. Az egyedi algoritmusfuttatást a `dwh.model_run` táblában rögzíti. A kiértékelési csomag szerződése az [ML-útmutatóban](ml.md) található.

## Riportnézetek

Az üzleti nézetek a legnagyobb sikeres és publikált batch-azonosítóra szűrnek. Az ETL-nézetek futó és sikertelen kísérleteket is mutatnak, az `etl_run.is_current_publication` jelöli a ténylegesen publikált futást. A Grafana felhasználó számára a `fitpulse_reporting` szerepkör biztosít olvasási jogosultságot.

| Nézetek a `reporting` sémában | Szemcsézettség és mértékek |
| --- | --- |
| `published_batch`, `kpi` | Egy sor a publikált futáshoz. A Gym-edzések és a Fitbit-napok külön számlálók. A Fitbit-felhasználók száma az aktivitási tény különböző felhasználóinak száma. A USDA-ételszám különböző FDC ID-kat számol. |
| `workout` | Egy elfogadott Gym-edzés. A kalória kcal-ban és az időtartam percben összegezhető. A BPM, BMI, életkor, magasság és súly egyedi megfigyelések, amelyek eloszlásként vagy átlagként elemezhetők. |
| `fitbit_day`, `fitbit_sleep`, `fitbit_heart_rate` | Egy Fitbit-felhasználó és forrásdátum. Az aktivitásnézet ugyanazon felhasználó/napi kulcshoz kapcsolja az alvást és a pulzust. A társított alvás- és pulzusmezők adathiánya `NULL` marad. A napi pulzusátlag a nyertes gyűjtési időszak elfogadott mintáinak átlaga. Az összes megfigyelt minta átlagához a napi átlagot a mintaszámmal kell súlyozni. |
| `fitbit_weight`, `fitbit_profile` | Egy időbélyeges súlymérés, illetve egy érvényességi intervallum. A súly kg, a BMI kg/m². A mérés napi lépéssávja az azonos Fitbit-felhasználó és dátum aktivitássorán keresztül érhető el. |
| `activity_profile` | Napi forrásidőszak és lépéssáv. A lépés és a kalória összege mellett elérhető a felhasználói napok és az alvással, illetve pulzussal lefedett napok száma. Az átlagos alvásidő csak a lefedett napokat átlagolja. |
| `food_snapshot`, `nutrient_profile` | Egy étel tápanyagadata API-lap és mértékegység szerint, illetve ennek összesítése kategóriánként. A lefedettség számlálója a közölt mennyiséggel rendelkező ételek száma. A nevező a kategória összes étele az adott lapon. Az összeg és átlag a közölt mennyiségeket használja, beleértve a közölt nullát. Ha minden érték hiányzik, mindkét aggregátum `NULL`. |
| `model_run` | Egy algoritmusfuttatás a publikált batchben, verzióval és konfigurációval. Az értékelési metrikákat a `reporting.ml_metric` tartalmazza. |
| `etl_run`, `etl_reconciliation`, `etl_log`, `etl_watermark`, `etl_api_audit` | Futtatási állapot, egyeztetési számlálók és kizárási okok, naplóüzenetek, watermarkok és API-kérések. |

A táplálkozási riport két önálló panelcsoportja a `food_snapshot` és `nutrient_profile` USDA-táblákat, illetve az `activity_profile` Fitbit-aggregátumokat használja. Az API élelmiszer-összetételt szolgáltat. Személyszintű fogyasztásra és okozati összefüggésre nincs megfigyelés.

A dátumszűrőkhöz használható a numerikus `date_key`. A Fitbit-napi drill-down kulcsa a `user_id` és a `date_key`, az edzésé a `workout_source_key`. A tápanyagokat `request_hash`, `nutrient_name` és `nutrient_unit` szerint lehet szűrni. Az egyeztetésnél a reprezentált pulzusrekordok minták, miközben a nyers és ténydarabszám felhasználó-napokat számol. A deduplikált vagy felülírt input kizárásként szerepel. A nyers találat és elutasítás nélküli stage-sor eltérésként jelenik meg.

A reprodukálható elfogadási bizonyítékok a [FP-030–FP-036 tesztjegyzőkönyvben](evidence/FP-030-036.md) találhatók.
