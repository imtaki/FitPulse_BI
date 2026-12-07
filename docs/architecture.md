# FitPulse BI – Architektúra és forrásszerződések (FP-003)

Ez a dokumentum a jóváhagyott specifikáció (`FitPulse_BI_specifikacio.docx`) architekturális döntéseit, adatfolyamát, forrásszerződéseit, metrikaszótárát és analitikai korlátait rögzíti az ETL-implementáció megkezdése előtt.

## 1. Végpontok közötti adatfolyam és konténerek

```mermaid
flowchart LR
    subgraph Forrasok["Külső források (4 logikai forrás)"]
        GYM["Gym CSV"]
        FIT["Fitbit CSV (2 időszak)"]
        EX["Gyakorlatkatalógus CSV"]
        FOOD["Élelmiszer REST/JSON API"]
    end

    subgraph Runtime["Lokális futtatókörnyezet"]
        PDI["PDI (Kitchen / Pan)\n.kjb / .ktr"]
        WEKA["Weka CLI / elemzés"]
    end

    subgraph Docker["Docker Compose"]
        MONGO[("MongoDB\nnyers JSON + lineage")]
        PG_STAGE[("PostgreSQL\nstage / raw")]
        PG_DWH[("PostgreSQL\ndwh / etl / reporting")]
        GRAFANA["Grafana\nread-only dashboardok"]
    end

    GYM --> PDI
    FIT --> PDI
    EX --> PDI
    FOOD --> PDI
    PDI --> MONGO
    MONGO --> PDI
    PDI --> PG_STAGE
    PG_STAGE --> PG_DWH
    PG_DWH --> WEKA
    WEKA --> PDI
    PG_DWH --> GRAFANA
```

### Konténerek és futtatók

- **PostgreSQL (Docker):** Központi adattárház és ETL-metaadat tár (`stage`, `raw`, `dwh`, `etl` sémák, valamint `reporting` nézetek).
- **MongoDB (Docker):** Nyers élelmiszer-API JSON-válaszok és kérés-lineage (`request_id`, időbélyeg, státusz, lapozás) változatlan tárolása.
- **Grafana (Docker):** Vizualizációs réteg, kizárólag read-only jogosultsággal a publikált `dwh` / `reporting` nézetekre.
- **PDI (Kitchen/Pan) és Weka:** Lokális futtatás macOS-on (vagy külön futtatóban); az ETL-transzformációk kizárólag `.kjb` és `.ktr` XML-artefaktumok.

## 2. Sémák, batch-modell és biztonsági határok

### PostgreSQL sémák
- `stage`: Forrásfájlok és API-lapok nyers, típusosítatlan vagy minimálisan ellenőrzött betöltési táblái.
- `raw`: Tisztított, deduplikált, természetes kulccsal ellátott forrásrekordok.
- `dwh`: Csillagséma dimenziók (`dim_*`), tények (`fact_*`) és SCD Type 2 történeti táblák.
- `etl`: Futtatási naplók (`etl_log`), batch-nyilvántartás (`etl_batch`), watermarkok és adatminőségi ellenőrzések eredményei.

### Batch-modell és publikálás
- Minden master job (`J90`) futtatás egyedi `batch_id`-t kap.
- A ténytáblák megőrzik a batch-pillanatképeket. Az üzleti riportnézetek a legújabb sikeres és publikált batchet jelenítik meg. Az ETL-monitorozás a futtatási kísérleteket külön mutatja. Az M3 részleteit az [adattárház útmutatója](warehouse.md) rögzíti.
- Kritikus adatminőségi hiba esetén a batch `failed` állapotban marad, az utolsó jó (`published`) batch érintetlen marad.

### Biztonsági határok
- Hitelesítő adatok, adatbázis-jelszavak és API-kulcsok kizárólag `.env` fájlban (gitignored) tárolhatók; XML-be, SQL-be vagy Git-előzményekbe nem kerülhetnek.
- A Grafana és a riportfelhasználók kizárólag `SELECT` jogosultságot kapnak a `reporting` nézetekre.
- A MongoDB nyers gyűjteményeit normál ETL-futás nem törölheti és nem írhatja felül.

## 3. Forrásszerződések

| Forrás | Formátum | Szemcsézettség (grain) | Természetes kulcs | Várt időszak / frissítés | Licenc / státusz |
| --- | --- | --- | --- | --- | --- |
| Gym CSV | CSV | 1 sor = 1 edzésalkalom (`workout_session`) | `(member_id, session_date, workout_type)` vagy forrás-ID | Statikus / periodikus köteg | Jelölt nyílt adatkészlet; pontos URL és licenc FP-020-ban rögzítendő |
| Fitbit CSV (2 időszak) | CSV | Napi aktivitás: `(user_id, activity_date)`; alvás: `(user_id, sleep_day)`; pulzus/súly: időbélyeges mérés | `(Id, ActivityDate)` / `(Id, SleepDay)` / `(Id, Date)` | Két külön időszak (inkrementális watermark-betöltés) | Nyílt kutatási adatkészlet; pontos URL és licenc FP-020-ban rögzítendő |
| Gyakorlatkatalógus CSV | CSV | 1 sor = 1 gyakorlat | `exercise_name` (normalizált név / forrás-ID) | Referencia-katalógus | Nyílt adatkészlet; pontos URL és licenc FP-020-ban rögzítendő |
| Élelmiszer REST/JSON API | REST / JSON | 1 dokumentum = 1 élelmiszer-tétel vagy API-lap | `food_id` / `fdc_id` + `request_id` | Paraméterezett, lapozott lekérdezés | Nyilvános API (kulcs `.env`-ben); pontos végpont és feltételek FP-020/FP-024-ben |

## 4. Metrikaszótár

| Metrika | Forrás | Mértékegység / típus | Számítási / tisztítási szabály |
| --- | --- | --- | --- |
| Kalória (`calories_burned`) | Gym, Fitbit | kcal (numerikus) | Negatív vagy irreális értékek reject/anomália ágra kerülnek |
| Időtartam (`duration_minutes`) | Gym, Fitbit | perc (numerikus) | Pozitív tartomány ellenőrzése; órából konvertálva, ha szükséges |
| Pulzus (`avg_bpm`, `max_bpm`, `resting_bpm`) | Gym, Fitbit | BPM (egész) | Élettani határok (pl. 30–220 BPM) ellenőrzése |
| Lépésszám (`total_steps`) | Fitbit | lépés/nap (egész) | Nemnegatív egész; napi grain |
| Alvás (`total_minutes_asleep`, `total_time_in_bed`) | Fitbit | perc (egész) | `minutes_asleep <= time_in_bed` konzisztencia-ellenőrzés |
| BMI (`bmi`) | Gym, Fitbit | kg/m² (numerikus) | Súly és magasság alapján ellenőrzött vagy forrásból átvett |
| Tápanyagok (`energy_kcal`, `protein_g`, `carbs_g`, `fat_g`) | Élelmiszer API | 100g-ra vagy adagra vetítve | Hiányzó értékek `NULL`-ként kezelve, nem nullázva |
| Modell-KPI-k (`rmse`, `mae`, `accuracy`, `f1`) | Weka | lebegőpontos | Kizárólag valós, reprodukálható futtatásból rögzítve |

## 5. Analitikai korlátok és üzleti szabályok

- **Populációk elkülönítése:** A Gym CSV és a Fitbit CSV különböző populációkat ír le. Tilos a két forrást személyszinten összekapcsolni (`JOIN` személyazonosítóra).
- **Ismeretlen demográfiai adatok:** A hiányzó demográfiai jellemzők (nem, korcsoport, tapasztalati szint) explicit `Unknown` dimenziótagra mutatnak; tilos szintetikus értékeket kitalálni.
- **Élelmiszer-összetétel korlátja:** Az élelmiszer-API összetételi katalógus, nem felhasználói fogyasztási napló. Személyszintű táplálkozási vagy ok-okozati állítás nem tehető.
- **Anomáliajelzés:** A detektált kiugró értékek (pl. extrém BPM vagy kalória) vizsgálandó jelzések, nem bizonyított csalás vagy szenzorhiba.

## 6. Nyitott kérdések és megoldatlan döntések

- Végleges forrás-URL-ek, pontos fájlnevek, letöltési dátumok, licencek és SHA-256 hashek rögzítése (FP-020).
- Az élelmiszer-API pontos végpontja és rate-limit paraméterei (FP-024).
- Oktatói jóváhagyás a projektlicenc kiválasztásához (amennyiben szükséges).
