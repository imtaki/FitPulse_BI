# GitHub governance és issue-automatizálás

## Cél

A 47 stabil issue, a mérföldkövek, címkék, projekttábla, bizonyítékok és a `MANAGEMENT.md` együtt teszik ellenőrizhetővé a teljes szállítást. A manifest a helyi kanonikus definíció; a sikeres szinkronizáció után a GitHub-issue állapotok az operatív igazságforrások.

## Identitás és függőségek

Minden issue-törzs első sora rejtett, egyedi azonosító:

```text
<!-- fitpulse:issue-key=FP-XXX -->
```

A cím módosítása tehát nem hoz létre új issue-t. A törzs `Függőségek` sorában először stabil FP-kulcsok szerepelnek. A `sync_issues.sh` első menete létrehozza vagy frissíti az issue-kat, a második menet pedig a kulcsokat valódi `#szám` hivatkozásokra cseréli. A szinkronizáció nem zár le issue-t és nem nyit újra lezárt elemet.

## Biztonsági modell

- Minden módosító parancs alapértelmezésben dry-run.
- Csak a pontos `--apply` kapcsoló engedélyezi a GitHub-módosítást.
- A dry-run a helyi fájlokat validálja, de nem igényel GitHub-hitelesítést.
- Apply előtt a közös könyvtár ellenőrzi a `gh`, `jq`, a hitelesítést és a célrepót.
- Token nem írható fájlba és nem adható meg parancssori argumentumban.
- Az issue-befejezés külön parancs, PR- és bizonyítékhivatkozás nélkül nem futtatható.

## Eszközök

| Szkript | Feladat |
| --- | --- |
| `validate_manifest.py` | Egyedi kulcsok, létező törzsek, ismeretlen függőségek, körök és metaadatok ellenőrzése |
| `lib.sh` | Közös argumentum-, repó-, hitelesítés- és markerkeresés |
| `bootstrap_labels.sh` | Címkék idempotens létrehozása/frissítése |
| `bootstrap_milestones.sh` | Mérföldkövek cím szerinti keresése, létrehozása/frissítése |
| `sync_issues.sh` | Kétmenetes issue- és függőséghivatkozás-szinkronizáció |
| `sync_project.sh` | Projekttábla, mezők és issue-elemek duplikációmentes kezelése |
| `next_issue.sh` | Legmagasabb prioritású nyitott, feloldott issue kiválasztása |
| `complete_issue.sh` | PR- és bizonyítékkötelezett kommentelés és lezárás |
| `audit_issues.sh` | Hiányzó/duplikált issue-k, címke- és állapoteltérések jelzése |
| `render_management.sh` | Csak a megjelölt `MANAGEMENT.md` állapotszakasz frissítése |
| `bootstrap_github.sh` | A teljes beállítás vezérlése |

## Szokásos munkafolyamat

```bash
# 1. Helyi szerződések ellenőrzése
python3 scripts/validate.py

# 2. Változások terve
./scripts/github/bootstrap_github.sh

# 3. Hitelesítés interaktívan; token sosem kerül fájlba
gh auth login

# 4. Szinkronizáció és audit
./scripts/github/bootstrap_github.sh --apply
./scripts/github/audit_issues.sh

# 5. Következő issue kiválasztása
./scripts/github/next_issue.sh
```

A `sync_project.sh` a repó tulajdonosának GitHub Projects V2 tábláját használja. A meglévő azonos nevű projektet keresi, hiányában hoz létre újat; a meglévő issue-elemeket nem duplikálja. A státuszmező opciói a `planning/project.json` szerintiek.

## Issue lezárása

```bash
./scripts/github/complete_issue.sh FP-001 \
  --pr https://github.com/imtaki/FitPulse_BI/pull/123 \
  --evidence docs/evidence/FP-001.md

# A fenti parancs csak ellenőrzött tervet ad; tényleges lezárás:
./scripts/github/complete_issue.sh FP-001 \
  --pr https://github.com/imtaki/FitPulse_BI/pull/123 \
  --evidence docs/evidence/FP-001.md \
  --apply
```

A parancs ellenőrzi a helyi bizonyítékfájl létezését vagy URL esetén annak formátumát. Lezáráskor PR- és bizonyítékhivatkozást tartalmazó kommentet ír. Az `--apply` nem helyettesíti a PR tényleges ellenőrzését és a CI sikerét.

## Állapot átadása

A `render_management.sh --apply` kizárólag a következő jelölők közötti tartalmat cseréli:

```text
<!-- fitpulse:management:start -->
<!-- fitpulse:management:end -->
```

A kézzel rögzített döntéseket, blokkolókat és következő lépéseket tartalmazó szakaszt nem írja felül.

## Hibakezelés

- **Hiányzó hitelesítés:** futtasd a `gh auth login` parancsot, majd ismételd meg a dry-run/apply lépést.
- **Duplikált marker:** ne hozz létre további issue-t; az audit által megadott számok alapján kézi rendezés szükséges.
- **Hiányzó függőség:** javítsd a manifestet, majd futtasd a validációt. Körös függőség nem szinkronizálható.
- **Részleges apply:** a műveletek idempotensek; az ok kijavítása után ugyanaz a parancs biztonságosan megismételhető.
- **Lezárt, de bizonyíték nélküli issue:** az audit jelzi; ne tekints elkészült munkafázisnak a szükséges PR/bizonyíték pótlásáig.
