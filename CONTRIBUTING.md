# FitPulse BI – fejlesztési útmutató

## Munka megkezdése

Minden munkafázis elején ellenőrizd:

1. a `MANAGEMENT.md` aktuális állapotát és következő lépéseit;
2. a `planning/issues/manifest.json` függőségeit;
3. a kiválasztott issue kanonikus törzsét a `planning/issues/bodies/` alatt;
4. a `docs/specification.md` fájlban hivatkozott jóváhagyott specifikációt.

A sikeres GitHub-szinkronizáció után az issue-állapot elsődleges forrása a GitHub, a munkafázisok közötti átadásé pedig a `MANAGEMENT.md`.

## Munkavégzési sorrend

1. Futtasd az issue-auditot, majd a `scripts/github/next_issue.sh` segítségével válassz olyan nyitott issue-t, amelynek minden függősége lezárt.
2. Egyszerre rendszerint csak egy issue legyen `In progress` állapotban. Ne kezdj függő funkciót a szükséges alapok előtt.
3. Az implementációval együtt készítsd el a teszteket, a magyar dokumentációt és a titkoktól mentes bizonyítékot.
4. Issue csak ellenőrzött implementációval, sikeres tesztekkel, bizonyítékkal és kapcsolódó PR-rel zárható.
5. A munkafázis végén frissítsd a `MANAGEMENT.md` állapotát és a releváns nyomon követhetőségi dokumentumokat.

## Architektúrális korlátok

- ETL-transzformációban Python vagy egyedi Java kód nem használható. A PDI-jobok `.kjb`, a transzformációk `.ktr` XML-artefaktumok; végrehajtásuk Kitchen/Pan feladata.
- Python kizárólag a standard könyvtárat használó repó-/manifestvalidációhoz és teszteléshez használható. Shell-eszközök a szolgáltatásokat és a futtatókat vezérelhetik, de nem helyettesíthetik a PDI transzformációs logikát.
- SQL használható a dimenzió-, tény-, adatminőségi és tesztlogikához.
- Ne adj hozzá webalkalmazást, felhőplatformot, streaminget vagy kapcsolat nélküli mikroszolgáltatásokat.
- A teljes lokális rendszer végül Docker Compose-mal, macOS-on, egy paranccsal legyen indítható, de a jelenlegi mérföldkőben ne hirdess még nem létező parancsot.
- A riportréteg csak sikeresen publikált batch-et mutathat; kritikus adatminőségi hiba nem publikálhat részleges batch-et.

## Analitikai és adatvédelmi szabályok

- A Gym- és Fitbit-adatok különböző populációkat írnak le. Ne kapcsold össze őket úgy, mintha azonos személyekről lenne szó.
- A hiányzó demográfiai jellemzőket explicit `Unknown` dimenziótagként kezeld; ne találj ki értékeket.
- Az élelmiszer-API összetételi katalógus, nem felhasználói fogyasztási napló. Személyszintű táplálkozási vagy ok-okozati állítás tilos.
- Anomália vizsgálandó jelzés, nem bizonyított csalás vagy szenzorhiba.
- Modellmetrika és üzleti következtetés csak valós, reprodukálható futtatás alapján rögzíthető.
- Nyers, licencileg korlátozott adat, hitelesítő adat, API-kulcs, valós token vagy személyes biztonsági másolat nem commitolható. Publikus CI csak szintetikus vagy szabadon terjeszthető fixture-adatokat használhat.

## Nyelv és stílus

- Minden Markdown-dokumentum, beleértve a kanonikus issue-törzseket, magyarul készül.
- A forráskód, scriptek, konfigurációk, parancsok és technikai azonosítók maradhatnak angolul; a technikai szakszavak a magyar szövegben is megtarthatók.
- A dokumentáció különböztesse meg egymástól a már ellenőrzött működést, a folyamatban lévő munkát és a tervezett képességeket.

## Biztonságos műveletek

- Git- és GitHub-módosításoknál tartsd be a felhasználói jóváhagyási szabályokat. GitHubot módosító eszközök alapértelmezetten dry-run módban futnak, és csak explicit `--apply` kapcsolóval hajtanak végre módosítást.
- A volume-törlés, watermark-reset és teljes újratöltés destruktív művelet: külön megerősítést igényel, és nem lehet mellékhatása egy normál indításnak vagy ETL-futásnak.
- Ne commitolj, pusholj, tagelj vagy adj ki release-t a felhasználó explicit kérése nélkül.
- A dokumentált repószerkezet vagy munkafolyamat megváltozásakor frissítsd ezt a fájlt és a kapcsolódó magyar dokumentációt.
