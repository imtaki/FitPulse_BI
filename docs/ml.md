# Weka-kiértékelés és visszatöltés

## Futtatás

Futtasd a J90-et publikálással, és alkalmazd a `010_ml.sql` migrációt. A `./fitpulse demo` alkalmazza a migrációkat és publikálja a fixture batch-et. Az ML-lépés egy konkrét, sikeresen publikált batch-et kér.

~~~bash
# Java 11 vagy újabb és Weka 3.8.6 a futásidejű függőségeivel.
mvn -B -f ml/pom.xml dependency:copy-dependencies
export WEKA_CLASSPATH="$PWD/ml/target/dependency/*"

# A batch számát a reporting.published_batch nézetből válaszd ki.
mkdir -p ml/output
./fitpulse ml 1 ml/output/batch-1
./fitpulse etl pdi/jobs/J11_ml.kjb -param:ML_OUTPUT_DIR=ml/output/batch-1
~~~

Az export a `pdi/export_ml.sh` szkripten és a közös PostgreSQL-kapcsolaton megy át. A `FITPULSE_DB_BACKEND=native` és a PostgreSQL kliens szokásos `PG*` változói natív adatbázishoz használhatók. A `WEKA_CLASSPATH` egy Weka 3.8.6 telepítés JAR-jaira is mutathat. Ismételt kiértékeléshez adj meg új kimeneti könyvtárat. Kitchenből a `J11_ml.kjb` közvetlenül indítható abszolút `ML_OUTPUT_DIR` paraméterrel. A közvetlen Kitchen-híváshoz a Compose-kapcsolatot a `FITPULSE_DB_BACKEND=compose` változó választja ki.

A kimenet tartalmazhat forrásazonosítókat és személyhez kapcsolható megfigyeléseket. Tartsd a gitből kizárt `ml/output/` könyvtárban. Megosztáshoz használj szintetikus batch-et vagy aggregált és tisztított kivonatot.

## Jellemzőszótár

| Mező | Típus | Feladat | Értelmezés |
| --- | --- | --- | --- |
| `age` | Numerikus, év | Prediktor mindkét modellben | Életkor |
| `weight_kg` | Numerikus, kg | Prediktor mindkét modellben | Testtömeg |
| `height_m` | Numerikus, m | Prediktor mindkét modellben | Testmagasság |
| `resting_bpm` | Numerikus, ütés/perc | Prediktor mindkét modellben | Nyugalmi pulzus |
| `workout_type` | Nominális | Prediktor mindkét modellben | `cardio`, `hiit`, `strength`, `yoga`, illetve `unknown` minden egyéb vagy hiányzó kategóriára |
| `calories_burned` | Numerikus, kcal | A regresszió célváltozója | A forrás által közölt edzési energia |
| `experience_level` | Nominális | Az osztályozás célváltozója | `Beginner`, `Intermediate`, `Advanced`. Minden más érték hiányzó címke |

A Weka ARFF fájlok név szerint engedélyezett prediktorokat és egy utolsó céloszlopot tartalmaznak. A természetes kulcsok a `partitions.tsv` fájlban maradnak. Az edzés végére ismert átlag- és csúcspulzus, az edzésidő, valamint a másik feladat célváltozója kimarad a prediktorokból. Az `activity.csv` a Fitbit-nap lépéseit, távolságát, aktivitási idejét és kalóriáját tartalmazza. A soraihoz a `activity-keys.tsv` ad kulcsot, az edzésmodellek pedig kizárólag Gym-megfigyeléseken tanulnak.

## Kiértékelési szerződés

- Az export egyetlen PostgreSQL-pillanatképet olvas, kanonikus kulcs szerinti sorrendben. A Weka seedje a felosztásnál és a RandomForestnél `50`. A rögzített osztályok szerint kevert csoportokból csoportonként lefelé kerekített 20% kerül tesztbe. Kettő vagy több megfigyelés esetén legalább egy tesztsor kerül ki, az egyelemű csoport a tanítópartícióban marad. Az ismeretlen osztály külön csoport. A két feladat ugyanazt a holdout-hozzárendelést használja.
- A hiányzó célváltozó az adott feladatban `excluded`. A hiányzó numerikus prediktor `?` az ARFF-ban. A Weka `ReplaceMissingValues` az éppen tanításra használt sorokból számítja a pótlást minden foldban és a végső betanításban.
- Az ötfoldos keresztvalidáció foldjait a csoportonként kevert tanítósorok ciklikusan kapják, a foldszám a `partitions.tsv` fájlban szerepel. A `distributions.tsv` partíciónként tartalmazza a darabszámokat, az osztályeloszlást vagy a regressziós cél minimumát, maximumát és átlagát. Üres tesztpartíció, ötnél kevesebb címkézett tanítósor, illetve osztályozáskor kettőnél kevesebb tanítóosztály esetén a futás kiírja a kihagyott feladatot és elkészíti az adatexportot, valamint az anomáliavizsgálatot.
- A regresszió a Weka `ZeroR` átlag-baseline-t, a `LinearRegression` modellt és egy 100 fás, egyszálú `RandomForest` modellt hasonlít össze a CV RMSE alapján. Az osztályozás a `ZeroR` többségi baseline-t és a `J48` döntési fát hasonlítja össze a támogatott osztályok makro-F1 értéke alapján. Holtversenyben az első modell marad, a baseline szerepel először.
- Az érintetlen tesztpartíción egyszer fut a kiválasztott modell és a baseline, illetve csak egy modell, ha a baseline nyert. A `predictions.tsv` és a `metrics.tsv` ugyanazokból a predikciókból készül. A regresszió RMSE-t, MAE-t, átlagos reziduumot, valamint értelmezhető esetben R²-t és Pearson-korrelációt közöl. Az osztályozás pontosságot, osztálytámogatást, értelmezhető precision/recall/F1 mutatókat és a teljes 3×3 konfúziós mátrixot közli.
- A `run.tsv` a batch-et, a Weka-verziót, a seedet, a foldszámot, a bemenet és az implementáció hashét, valamint a fájlok várt darabszámát adja. A `models.tsv` az algoritmust, a beállításokat, a modell-/szabályverziót és a kiválasztást rögzíti. A `SHA256SUMS` tartalmazza az ARFF-ok, a partíciók és a betölthető fájlok hashét.

A két célváltozóhoz tartozó becslés a Gym-forrás címkéire érvényes. A kalória forrásértéke mérési vagy becslési hibát tartalmazhat. Az edzéstípus az edzettség közvetett jelzője lehet, a demográfiai és nyugalmi jellemzők hatása csoportonként eltérhet. A Gym-forrásban nincs olyan stabil személyazonosító, amely személyenként elkülönített kiértékelést tenne lehetővé. Az eredmény megfigyelésszintű, a valós forráshoz tartozó teljesítményt és osztályarányokat egy tényleges futásból kell meghatározni. A kiválasztott lineáris modell együtthatói a `regression-coefficients.txt` fájlban ellenőrizhetők, és együttjárást írnak le.

## Anomáliák

| Verzió | Jellemző | Feltétel |
| --- | --- | --- |
| `domain-1` | Gym nyugalmi, átlag- és csúcspulzus | A megengedett forrástartományok rendre 25–150, 30–220 és 30–230 BPM |
| `domain-1` | Gym átlag- és csúcspulzus | Az átlag nagyobb a csúcsnál |
| `domain-1` | Gym edzésidő | A nulla vagy negatív idő külön okkódot kap, a 240 percnél hosszabb edzés vizsgálati jelzést kap |
| `domain-1` | Fitbit napi pulzus | Mindhárom pulzusérték megengedett tartománya 30–220 BPM. A minimum, átlag és maximum sorrendje kötelező |
| `iqr-1` | Gym és Fitbit átlagpulzus | Weka `InterquartileRange`, külön populációnként. Legalább 8 tartomány- és sorrendellenőrzésen átment átlagpulzus és pozitív IQR szükséges. A határok Q1 − 1,5 × IQR és Q3 + 1,5 × IQR. A 3 × IQR-en túli szélsőértékek is jelzést kapnak |

A jelzések megőrzik a megfigyelt értéket, a rendelkezésre álló határokat, az okot, a forráskulcsot és a szabály-/modellverziót. A vizsgálat a publikált tényeket csak olvassa. A korábbi szigorú DQ-kapun elutasított forrássorok a meglévő karanténban maradnak, ahol önállóan követhetők. A jelzés vizsgálati prioritást ad. Csalást vagy szenzorhibát csak külön vizsgálat állapíthat meg.

## J11 és a riportréteg

A J11 ellenőrzi a fájlhasheket, a TSV-sémát, a darabszámokat, az értékelési egyeztetést és a rekordok forrástényhez tartozását. A batch az alapfutásból, a tényrekord a természetes kulcsból oldódik fel. A J11 a meglévő `dwh.register_model` függvénnyel regisztrálja az algoritmust, a konfigurációt, a tanító ARFF hashét, a seedet és a verziót. A `reporting.model_run` mutatja az egyes algoritmusfuttatásokat. A staging és a publikálás egyetlen PostgreSQL-tranzakcióban fut. Az azonos csomag újratöltése ugyanazokat a darabszámokat adja, a hibás csomag hibakóddal áll le.

A Grafana meglévő riportjogosultságával elérhető a `reporting.ml_run`, a `reporting.ml_metric`, a `reporting.ml_prediction` és a `reporting.ml_anomaly` nézet. Szűréshez a `model_run_id` és a `partition` használható. Az értékelési partíciók `train_cv` és `test`, az anomáliáké `screening`. A `reporting.ml_anomaly` a forrás batch-et és a Gym-forrásfájlt vagy a Fitbit-forrásperiódust is visszaadja. A modellpanelek az FP-066 feladatban erre a szerződésre épülnek.

A szintetikus mérés és az elfogadási tesztek eredményei az [M5 tesztjegyzőkönyvben](evidence/FP-050-054.md) találhatók.
