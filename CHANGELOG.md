# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **2FA-Code-Autofill in der Extension** — beim Fokussieren eines One-Time-Code-Feldes (`autocomplete="one-time-code"` oder Heuristik) bietet die Fill-Box den aktuellen TOTP-Code des passenden Eintrags an (bevorzugt der zuletzt in diesem Tab ausgefüllte Login), mit Live-Countdown und automatischem Nachladen des nächsten Codes. Nach einem normalen Login-Fill eines Eintrags mit TOTP-Secret wird der Code automatisch in die Zwischenablage kopiert („2FA code copied"). Neue Einträge im Popup akzeptieren ein 2FA-Secret als Base32 oder `otpauth://`-URI (`parseOtpauthUri` in shared-ts). Das Secret verlässt nie den Background-Worker
- **Kreditkarten- & Identitäten-Autofill in der Extension** — der Feld-Classifier erkennt Checkout-/Adressfelder (autocomplete-Tokens + EN/DE-Heuristiken); der Picker zeigt nur Namen + unkritischen Hint (`•••• 1234`), erst nach Auswahl wird entschlüsselt und alle erkannten Felder des Formulars gefüllt (inkl. Selects für Ablaufmonat/Land). Popup kann typisierte Einträge anlegen (Login/Karte/Identität/Notiz), Detailansicht rendert alle Feldtypen mit Maskierung
- **Wallet-Tab in der App** — eigener Bereich in der Bottom-Navigation, der Karten, Identitäten, Bankkonten und Lizenzen gruppiert verwaltet, mit Schnellanlage pro Typ
- **„Sign in with …"-Merker, geräteübergreifend** — Einträge haben ein neues E2E-verschlüsseltes Feld `sign_in_with` (Google/Apple/Microsoft/GitHub/Facebook), editierbar im Extension-Popup, in der App (Dropdown beim Login-Typ) und sichtbar in `pwmgr get`. Die Extension erkennt SSO-Logins weiterhin automatisch (Klick-Heuristik + Beobachtung der OAuth-Navigation, inkl. `window.open`-Popups) und schreibt den Provider in den passenden Eintrag — damit synct der Merker über alle Geräte; ohne passenden Eintrag bleibt ein gerätelokaler Fallback. Beim nächsten Besuch erscheint der Badge „You sign in here with Google →", der den Provider-Button der Seite anklickt; × vergisst lokal **und** im Eintrag
- **Papierkorb (Soft-Delete)** — Löschen verschiebt Einträge in den Papierkorb statt sie unwiderruflich zu entfernen; Wiederherstellen und endgültiges Löschen in App (Settings → Trash) und CLI (`pwmgr trash list|restore|purge`), automatische Bereinigung nach 30 Tagen (Server-Purge-Loop)
- **Favoriten** — Einträge lassen sich markieren (Stern in Extension-Popup, App-Detail und CLI `pwmgr favorite`) und sortieren überall zuerst
- **Eintrags-Historie** — jede Änderung sichert den vorherigen verschlüsselten Stand (bis zu 20 Versionen, inkl. der damaligen per-User-Keys → E2E bleibt intakt). Anzeigen/Entschlüsseln/Wiederherstellen im History-Sheet der App und via `pwmgr history <name> [--restore <id>]`; Restore ist rein server-seitig und versioniert vorher den aktuellen Stand
- **Passwort-Health-Report** — vault-weite Analyse auf schwache, wiederverwendete, alte und geleakte Passwörter, mit Gesamt-Score. In der Extension als eigener `./health`-Tab (Report entsteht im Background — Passwörter erreichen das Popup nie) und in der App unter Settings → Password health. Der Breach-Check ist opt-in und nutzt die HIBP-Range-API mit k-Anonymität: nur die ersten 5 Zeichen des SHA-1-Hashes verlassen das Gerät. Die Stärke-Heuristik ist ein 1:1-Port von `CheckStrength` (CLI) nach TS und Dart mit identischen Test-Vektoren
- Neue Endpoints: `GET /entries/trash`, `POST /entries/{id}/restore`, `DELETE /entries/{id}/permanent`, `PUT /entries/{id}/favorite`, `GET /entries/{id}/versions[/{vid}]`, `POST /entries/{id}/versions/{vid}/restore`; Migration `000007` (deleted_at, favorite, entry_versions, entry_version_keys)

- **Tiefere Suche in der App** — der Suchindex der Eintragsliste indexiert jetzt neben dem Benutzernamen auch E-Mail, Namen, Firma, Telefon, Adresse, Notizen, Custom-Field-Labels/-Werte, Karteninhaber sowie die letzten 4 Stellen von Karte/IBAN/Kontonummer (Passwörter, CVV und volle Nummern bewusst nicht). AutoFill-Sync lässt Einträge mit Passwort ohne Benutzernamen nicht mehr weg und liefert den Eintragstyp mit
- **Eigene Felder umsortieren** — im Bearbeiten-Dialog der App lassen sich die eigenen Felder eines Eintrags am Griff links vom Label per Drag & Drop verschieben. Die Reihenfolge wird mit dem Eintrag gespeichert und erscheint so auch auf den anderen Geräten. Unbekannte Schlüssel innerhalb eines Feldes bleiben beim Speichern jetzt ebenfalls erhalten
- **Text in Einträgen markierbar** — in der Detailansicht der App lassen sich Notizen, Benutzername, URL, Adresse, IBAN und die übrigen Klartextfelder mit der Maus oder per langem Tippen markieren und kopieren. Passwörter, CVV und andere Geheimnisse bleiben maskiert und werden erst nach dem Aufdecken markierbar
- **Tags für Einträge** — Einträge lassen sich in App, Extension und CLI mit Tags versehen. Die Tags liegen verschlüsselt in den Eintragsdaten, der Server sieht sie nie. In der App filtert eine Chip-Leiste über der Eintragsliste nach Tags; bei mehreren gewählten Tags bleiben nur Einträge, die alle tragen. Im Suchfeld wirkt `#tag` als Filter, normaler Suchtext findet auch Tag-Namen, und ein Tipp auf einen Tag in der Detailansicht öffnet die gefilterte Liste. Das Extension-Popup filtert genauso, zeigt die Tags in Liste und Detailansicht und hat beim Anlegen ein Tag-Feld mit Vorschlägen. Die CLI hat `pwmgr add --tag`, `pwmgr update --add-tag`/`--remove-tag`/`--clear-tags`, `pwmgr list --tag` und den neuen Befehl `pwmgr tags`. Groß- und Kleinschreibung zählen nicht, ein Tag hat höchstens 40 Zeichen
- **Passwort-Generator mit wählbaren Sonderzeichen** — App, Extension und CLI lassen einstellen, welche Sonderzeichen ein erzeugtes Passwort enthalten darf, dazu die Länge, die vier Zeichenklassen und „mehrdeutige Zeichen vermeiden". Vorbelegt ist `!@#$%^&*()_+-=[]{}|;:,.<>?`. Die Standards gelten pro Gerät und stehen in den Einstellungen der App, auf der Optionsseite der Extension und in der CLI-Config (`pwmgr generate --save-defaults`, Einstellungen der TUI)
- **Generator-Dialog** — Generate-Buttons füllen das Feld nicht mehr sofort. Ein Dialog zeigt das Passwort mit seiner Stärke, erzeugt auf Wunsch neu und lässt die Optionen für dieses eine Passwort ändern. Erst „OK" trägt es ein. Das gilt in der App, beim Anlegen im Extension-Popup, in der Box auf Registrierungsseiten (jetzt mit „regenerate" und aufklappbaren Optionen), bei `pwmgr add` und in der TUI
- **Generator für eigene Passwortfelder** — eigene Felder vom Typ Passwort haben in der App einen Generate-Button
- **Einträge in der Extension bearbeiten** — die Detailansicht im Popup hat ein Bearbeiten-Formular für alle Eintragstypen: Name, URL, Typfelder, Notizen, Tags und eigene Felder, die sich ändern, ergänzen, entfernen und umsortieren lassen. Dateifelder bleiben unverändert. Passwortfelder haben den Generator-Dialog. Gespeichert werden nur die geänderten Felder, auf Basis des aktuellen Stands vom Server. Sperrt der Tresor beim Bearbeiten, bleiben die Eingaben im offenen Popup erhalten
- **Sperrgrund in der Extension** — der Entsperr-Bildschirm nennt Zeitpunkt und Grund der letzten Sperre: Leerlauf, Lock-Knopf, zu viele falsche PINs, Browser-Neustart, neu geladene Extension oder unbekannt. Die Optionsseite listet unter „recent locks" die letzten Ereignisse. Gespeichert werden nur Grund und Zeit, und nur auf dem Gerät
- **Komplett überschreiben beim Import** — wer Duplikate überschreibt, kann in der App „Overwrite completely" ankreuzen oder in der CLI `--replace-all` setzen. Der Eintrag besteht danach genau aus dem Inhalt der Datei. Schlüssel, Ordner, Match-Patterns und Favorit bleiben
- **Tags in Import und Export** — die eigene CSV hat die Spalte `tags`, Bitwarden das Feld `passbubble_tags`. 1Password und KeePass (`.kdbx`, nur CLI) nutzen ihre eigenen Tags
- **CLI nimmt Eintrags-IDs** — `get`, `update`, `delete`, `totp-code`, `totp-delete`, `favorite` und `history` akzeptieren statt des Namens auch die ID
- **Nach dem Entsperren zurück zur letzten Seite** — sperrt die App oder läuft die Sitzung ab, öffnen Entsperren und Login danach die Seite, auf der man zuletzt war, etwa einen Eintrag. Bisher ging es immer zur Liste. In der Web-App steht die Seite als `?from=` in der Adresse, deshalb kommt man auch nach dem Neuladen des Tabs dorthin zurück. Wer sich selbst abmeldet, beginnt nach dem nächsten Login wieder bei der Liste
- **Tray-Icon unter Linux** — die Desktop-App zeigt ein Icon im Panel, auf GNOME über die AppIndicator-Erweiterung, unter KDE und anderen Desktops direkt. Solange der Tresor entsperrt ist, ist das Schloss im Icon offen. Das Menü öffnet die App, springt zur Suche, zu einem neuen Eintrag, zum Generator oder zu einem Favoriten, sperrt den Tresor und beendet die App. Bei gesperrtem Tresor kommt zuerst der Entsperr-Bildschirm und danach die gewählte Seite, Favoriten erscheinen erst nach dem Entsperren. Ist gerade ein Eintrag im Bearbeiten-Dialog offen, holt das Menü nur das Fenster nach vorn, damit keine Änderungen verloren gehen. Schließt man das Fenster, läuft die App im Tray weiter; abschalten lässt sich das in den Einstellungen unter „Desktop“. Ein zweiter Start holt das laufende Fenster zurück, statt eine weitere Instanz zu öffnen. Das Icon spricht D-Bus direkt (StatusNotifierItem und dbusmenu) und braucht kein libappindicator

- **Passkeys** — Passbubble speichert Passkeys im Tresor und meldet sich damit an. In Brave, Chrome und Firefox übernimmt die Extension die Anfragen einer Website: Beim Registrieren fragt ein Dialog oben rechts, in welchen Eintrag der Passkey soll, beim Anmelden zeigt er die passenden Konten. Wartet ein Login-Feld auf einen Passkey, erscheinen die Konten auch in der Box am Feld, neben den Vorschlägen des Browsers. „Use another device“ gibt die Anfrage an den Browser zurück, etwa für einen Sicherheitsschlüssel oder das Handy. Der Passkey liegt verschlüsselt im Login-Eintrag wie ein Passwort und ist damit auf allen Geräten da. Die App zeigt die Passkeys eines Eintrags auf seiner Detailseite, verschiebt und löscht sie und nimmt einen Passkey auch von Hand auf (Private Key als PEM oder Base64). Der Bitwarden-Import und -Export in App und CLI übernimmt Passkeys (`fido2Credentials`), die App liest außerdem das Credential-Exchange-Format (CXF) als Datei. `pwmgr get` listet Website, Benutzer und Datum der Passkeys, nie den Schlüssel. Auf der Optionsseite der Extension lässt sich die Funktion abschalten oder für einzelne Websites sperren. Freigabe-Links lassen Passkeys weg. Das Format steht in `docs/passkeys.md`
- **Eintragstyp „Server“** — mit Host, Port, Benutzer, Passwort, SSH-Key und Key-Passphrase, alles außer dem Host optional. App, Extension und CLI (`pwmgr add -t server`, mit `--host`, `--port` und `--key-file`) legen ihn an und zeigen ihn, dazu eine Kopierzeile mit dem fertigen `ssh`-Befehl. Der Key wird unverändert gespeichert, samt Zeilenumbruch am Ende
- **`pwmgr ssh <Eintrag>`** — verbindet sich mit dem Server aus einem Server-Eintrag, weitere ssh-Argumente folgen nach `--`. Den SSH-Key hält pwmgr für die Dauer der Sitzung in einem eigenen Agent auf einem privaten Socket: Er landet nie auf der Platte und nie im ssh-agent des Benutzers. Ein gespeichertes Passwort gibt pwmgr einmal an ssh weiter, und nur an eine Passwort-Abfrage für genau diesen Host. Host-Key-Fragen und 2FA-Codes beantwortet man wie gewohnt im Terminal. `--print` zeigt nur den Befehl. Unter Windows gibt es den Befehl noch nicht
- **Importierte Einträge in den Job-Details** — nach einem Import listen die Job-Details der App unter „Created and updated entries“ jeden angelegten und jeden überschriebenen Eintrag. Ein Tipp öffnet den Eintrag, mit Zurück landet man wieder bei den Jobs. Wie das Log gibt es die Liste nur für Jobs aus der laufenden Sitzung
- **Passkeys am iPhone** — Passbubble ist auf dem iPhone ein Passkey-Anbieter. Safari und Apps bieten Passbubble beim Registrieren und Anmelden neben dem iCloud-Schlüsselbund an, die Passkeys der Website stehen in der AutoFill-Liste oben. Vor jedem Speichern und jeder Anmeldung fragt das iPhone Face ID oder den Gerätecode ab. Ein neuer Passkey funktioniert sofort und landet beim nächsten Entsperren der App im passenden Eintrag. Ohne Gerätecode lehnt Passbubble Passkeys mit einem Hinweis ab, damit die Website auf einen anderen Weg ausweichen kann
- **Import aus Apple Passwörter** — ab iOS 26 und macOS 26 bietet die Passwörter-App Passbubble als Ziel an, wenn man Daten an eine andere App exportiert. Passwörter, Passkeys, 2FA-Codes, Notizen und Karten laufen durch den normalen Import mit Dublettenabgleich, in Apple Passwörter bleiben sie erhalten. Ist der Tresor gesperrt, wartet der Import bis zum Entsperren
- **AutoFill und Passkeys am Mac** — ab macOS 14 ist Passbubble auch am Mac ein AutoFill-Anbieter. Safari schlägt Logins und Passkeys aus Passbubble vor, ab macOS 15 auch 2FA-Codes. Vor jedem Ausfüllen fragt der Mac nach Touch ID oder dem Anmeldepasswort, die App selbst darf dabei gesperrt sein. In der Liste füllt Return den Login und ⌥ Return den 2FA-Code. Das hilft auf Seiten, deren Code-Feld Safari für ein Login-Feld hält: Der Code landet dann in dem Feld, in dem der Cursor steht. Ein Rechtsklick kopiert Benutzername, Passwort oder Code. Wer Passbubble in den Systemeinstellungen erst nach dem Entsperren einschaltet, holt die App danach einmal nach vorn, dann kennt Safari die Einträge
- **Zurück mit der Maus-Seitentaste** — in der Desktop-App geht die Zurück-Taste an der Seite der Maus einen Schritt zurück, wie die Zurück-Taste unter Android: Sie schließt den obersten Dialog oder verlässt die Seite. In der Web-App übernimmt das weiterhin der Browser
- **Entsperren mit Security Key unter Linux** — die Desktop-App entsperrt den Tresor mit einem FIDO2-Key statt mit dem Master-Passwort, etwa mit einem YubiKey oder einem iPhone mit PhoneKey. Unter Einstellungen → Security keys meldet man einen Key mit dem Master-Passwort an, danach steht auf dem Entsperr-Bildschirm „Use security key“. Der Key muss den Nutzer selbst prüfen, per Fingerabdruck, Touch ID oder FIDO-PIN, und hmac-secret können; aus dessen Geheimnis entsteht der Schlüssel, der den Hauptschlüssel verpackt. Der Server bekommt davon nichts mit. Mehrere Keys pro Gerät gehen, Abmelden entfernt sie. Gebraucht wird libfido2 aus der Distribution, Details in `docs/security-keys.md`
- **Schnellsuche unter Linux** — wie Quick Access in 1Password: „Quick search…“ im Tray-Menü oder `passbubble-app --quick-search` öffnet ein kleines Fenster mit Suchfeld. Für eine Tastenkombination legt man den Befehl in GNOME als eigenes Tastenkürzel an, etwa auf Strg+Umschalt+Leertaste. Jeder Treffer hat zwei Knöpfe: Kopieren öffnet ein Menü mit Benutzername, Passwort und 2FA-Code, soweit der Eintrag sie hat, der zweite öffnet den Eintrag im Tresor. Mit der Tastatur wählen die Pfeiltasten einen Treffer, Enter öffnet das Menü, Umschalt+Enter den Eintrag, Esc schließt. Nach dem Kopieren oder einem Klick daneben verschwindet das Fenster, damit die App davor wieder den Fokus hat, und bekommt Größe und Seite von vorher zurück. Bei gesperrtem Tresor kommt im kleinen Fenster zuerst das Entsperren. Details in `docs/quick-search.md`
### Changed
- **Suche mit mehreren Wörtern** — App, Extension, TUI und `pwmgr search` zerlegen den Suchtext in Wörter. Ein Eintrag passt, wenn jedes Wort irgendwo in ihm vorkommt, in beliebiger Reihenfolge: „ionos neu“ findet auch „Neu IONOS“, und die Wörter dürfen in verschiedenen Feldern stehen, etwa im Namen und in der URL. Bisher musste der Text am Stück dastehen. In `pwmgr search` sind `%` und `_` außerdem gewöhnliche Zeichen und keine Platzhalter mehr
- **AutoFill am iPhone ohne Umweg über die App** — die AutoFill von Passbubble entsperrt sich selbst mit Face ID oder dem Gerätecode, auch wenn die App gesperrt ist. Dafür bleiben Logins, 2FA-Schlüssel und Passkeys der AutoFill nach dem Sperren auf dem iPhone, nur auf diesem Gerät, nicht im Backup und nur nach Face ID oder Gerätecode lesbar. Jede AutoFill-Anfrage fragt neu, Abmelden löscht alles. Ohne Gerätecode bleibt es wie bisher: Sperren löscht die Daten, und die AutoFill schickt einen in die App
- **CLI rät nicht mehr bei gleichen Namen** — `get`, `update`, `delete`, `totp-code`, `totp-delete`, `favorite` und `history` brauchen jetzt einen exakten, eindeutigen Namen. Teilen sich mehrere Einträge einen Namen, listet die CLI ID, Benutzername und Host auf und ändert nichts. `totp-delete` konnte bisher auch einen Treffer löschen, dessen Name den Suchbegriff nur enthielt. Der Import überschreibt in App und CLI keinen Eintrag mehr, wenn mehrere passen, und zählt das als Fehler
- **Box auf Registrierungsseiten bei gesperrtem Tresor** — sie zeigt jetzt wie auf Login-Seiten einen Entsperr-Knopf, danach erscheint der Generator
- **Web-App und `/health` ohne langes Zwischenspeichern** — der Server schickt für `/web/` und `/admin/` `Cache-Control: no-cache` mit ETag, für `/health` `no-store`. Flutter vergibt keine Dateinamen mit Hash, deshalb lieferte ein vorgeschalteter Cache nach einem Deploy bis zu vier Stunden die alte App. Unveränderte Dateien kosten dank ETag nur eine 304-Antwort
- **`PUT /entries/{id}` kann die URL leeren** — `url: ""` löscht sie, ohne das Feld bleibt sie wie bisher
- **`pwmgr backup` bricht an einem unlesbaren Eintrag nicht ab** — die übrigen Einträge landen im Backup, die fehlenden stehen namentlich in der Ausgabe, und der Befehl endet mit einem Fehlercode
- **Ein Backup-Weg für CLI und TUI** — die TUI schreibt Backups jetzt genauso wie `pwmgr backup`: vollständige Eintragsdaten als JSON mit Dateirechten 0600. Ihr alter Weg scheiterte immer und hätte eigene Felder, Tags und Kartendaten ausgelassen. Alte `pwmgr-backup-*.tar.gz` lassen sich nicht mehr auflisten oder einspielen, `pwmgr restore` konnte sie aber schon vorher nicht lesen. Die Doku nennt Backups nicht mehr verschlüsselt, weil sie es nie waren
- **Docker-Image entsteht auch bei Änderungen an der App** — `docker.yml` startet jetzt auch bei `flutter_app/**`, weil das Image die Web-App enthält
- **Passwörter entstehen auf dem Gerät** — App, Extension und CLI erzeugen Passwörter selbst und rufen `POST /api/v1/generate` nicht mehr auf. Bisher sah der Server jedes erzeugte Passwort im Klartext. `pwmgr generate` braucht dadurch keinen Login mehr und läuft auch offline. Der Endpoint bleibt für ältere App-Versionen bestehen
- **Einträge entschlüsseln sich beim Öffnen** — die Detailansicht der App zeigt die Felder sofort, ohne Tipp auf DECRYPT, solange der Tresor entsperrt ist. Geheimnisse bleiben maskiert, bis man sie aufdeckt. Bei gesperrtem Tresor oder einem Fehler bleibt der Button
- **Server-Image läuft auf Alpine 3.24** — für Alpine 3.21 endet der Support am 01.11.2026. CI- und Release-Workflow holen außerdem per `check-latest` immer das neueste Go 1.26.x und nehmen nicht mehr die Version, die zufällig auf dem Runner zwischengespeichert ist
- **Extension bleibt entsperrt, bis das Auto-Lock greift** — die entsperrte Sitzung liegt jetzt in `chrome.storage.session` (nur im Arbeitsspeicher, für Content-Scripts nicht lesbar) und übersteht damit das Beenden des Service Workers, das Chrome nach rund 30 Sekunden ohne Ereignisse auslöst. Das Refresh-Token und die verschlüsselten Schlüssel liegen in `chrome.storage.local`. Nach einem Browser-Neustart oder Extension-Update verlangt die Extension deshalb nur noch das Master-Passwort und keinen kompletten Login. Wer keine PIN gesetzt hat, muss sich nach diesem Update einmal neu anmelden, weil Chrome den alten Sitzungsspeicher beim Update leert
- **Popup-Suche mit der aktuellen Seite als Platzhalter** — das Popup öffnet weiterhin mit den Einträgen der aktiven Seite, der Hostname steht aber nur noch als Platzhalter im Suchfeld. Wer tippt, sucht damit sofort nach einer anderen Seite, ohne erst den Hostnamen zu löschen. „show all" wechselt in die Ordneransicht, und das Suchfeld hat beim Öffnen den Fokus
- **Eigenes Rate-Limit für den Token-Refresh** — `/auth/refresh` teilt sich das Limit nicht mehr mit Login und Registrierung und darf 30 Anfragen pro Minute stellen. Die Limits zählen jetzt pro echter Client-IP (letzter `X-Forwarded-For`-Eintrag des vorgeschalteten Proxys) statt pro TCP-Verbindung. Hinter nginx bekam bisher jede Anfrage einen eigenen Zähler, wodurch das Login-Limit wirkungslos war

- **Passwort bei Logins mit Passkey optional** — hat ein Login-Eintrag einen Passkey, speichert die App ihn auch ohne Passwort. Der Passwort-Check zählt solche Einträge nicht als leeres Passwort
### Fixed
- **Linux-Desktop zeigte kein App-Icon** — gdk-pixbuf erkennt eine SVG-Datei nur, wenn `<svg` in ihren ersten Bytes steht. Im App-Icon stand davor der Lizenzkommentar, deshalb fehlte das Icon in Dock, App-Übersicht und Suche. Der Kommentar steht jetzt innerhalb von `<svg>`
- **Linux-Release ohne Krypto-Bibliothek** — `passbubble-linux-x64.tar.gz` enthielt `libpassbubble_crypto.so` nicht. Die App aus dem Paket konnte deshalb kein ML-KEM und die Einträge eines Kontos mit Post-Quanten-Schlüsseln nicht öffnen. Der Release-Job baut die Bibliothek jetzt, `flutter build linux` legt sie nach `lib/`, und die App findet sie dort ohne `PASSBUBBLE_CRYPTO_LIB`
- **App hing beim Start in einer Weiterleitungsschleife** — lag noch eine Sitzung ohne Server-URL im Speicher, etwa unter Linux von einem älteren Build im Schlüsselbund, sprang die App zwischen Einrichtung und Entsperren hin und her und zeigte nur „redirect loop detected“. Ohne Server-URL bleibt sie jetzt bei der Einrichtung, danach geht es zum Login
- **Geteilte Einträge wurden nach dem Bearbeiten für die Empfänger unlesbar** — App und Extension erzeugten bei jedem Speichern einen neuen Datenschlüssel, den nur die bearbeitende Person lesen konnte. Beide behalten jetzt den vorhandenen Schlüssel, wie es die CLI schon tat. Lässt er sich nicht öffnen, bleibt der Eintrag unverändert. Bereits betroffene Freigaben heilt das nicht
- **Wiederherstellen einer Version sperrte spätere Empfänger aus** — wer erst nach dieser Version Zugriff bekommen hatte, verlor seinen Schlüssel
- **Bearbeiten in der App konnte einen Eintrag leeren** — ließ sich der Eintrag beim Öffnen nicht entschlüsseln, überschrieb Speichern ihn mit dem leeren Formular. Das ist jetzt gesperrt
- **App-Import verschob überschriebene Einträge in den Hauptordner** und zählte einen Eintrag ohne nutzbaren Schlüssel als aktualisiert
- **Überschreiben beim Import löschte Felder, die in der Datei leer waren** — eine CSV ohne Notizen entfernte Notizen, eigene Felder und Dateianhänge, die App auch das 2FA-Secret. Davor ersetzte die App den ganzen Eintrag samt Tags, „Sign in with"-Merker und Bankdaten, die CLI tat das bis jetzt. In App und CLI ersetzen nur noch Werte aus der Datei die vorhandenen, alles andere bleibt. Eigene Felder werden nach Bezeichnung zusammengeführt
- **Falsche 2FA-Codes bei eigenen Einstellungen** — App, Extension und TUI rechneten immer mit SHA1, 6 Stellen und 30 Sekunden. Sie nutzen jetzt die gespeicherten Werte und verstehen auch `otpauth://`-URIs
- **Passwort als 2FA-Secret aus der TUI** — die TUI schrieb bei neuen Passwort-Einträgen das Passwort zusätzlich in `totp_secret`. Die Extension konnte daraus einen falschen Code erzeugen und in die Zwischenablage kopieren, und `pwmgr get` zeigte das Passwort als „TOTP Secret". Die TUI schreibt das nicht mehr, und alle Clients ignorieren einen Wert, der dem Passwort gleicht
- **TUI: Auto-Lock und Zwischenablage setzten nach dem ersten Formular aus** — ein offenes Formular schluckte den Takt, die Sperre griff danach nie mehr, und kopierte Geheimnisse blieben in der Zwischenablage. Tippen zählt jetzt als Aktivität, und die Sperre verwirft offene Formulare und Share-Links
- **TUI: Bearbeiten legte Duplikate an und verlor Daten** — URL, Ordner, Notizen, eigene Felder und Tags gingen verloren, bei geändertem Namen unter Umständen der ganze Eintrag. Bearbeiten ändert den Eintrag jetzt an Ort und Stelle
- **TUI: Aktionen trafen den falschen Eintrag** — Löschen und die Detailansicht nahmen den ersten Eintrag mit diesem Namen, die Detailansicht konnte so das Passwort eines anderen Eintrags zeigen. Beides läuft jetzt über die ID, und gleichnamige Zeilen der Liste zeigen Host oder Kurz-ID
- **Import und Export verloren Daten** — die CLI gab Passwort- und Dateifelder als Text aus. Der Bitwarden-Export ließ das 2FA-Secret von Passwort-Einträgen weg, in der App auch URL und 2FA vieler Typen, und exportierte Identitäten leer. Bankdaten und Lizenzschlüssel fehlten ganz. Was das Format nicht kennt, landet jetzt als eigenes Feld im Bitwarden-Export, und der CSV-Export meldet, was er auslässt. Der App-Import machte aus Dateifeldern einer Bitwarden-Datei Passwortfelder
- **Import traf den falschen Typ** — eine Karte „Visa" aus einer Datei konnte einen Login „Visa" überschreiben. Duplikate müssen jetzt zur selben Typfamilie gehören, sonst entsteht ein neuer Eintrag. Zwei gleichnamige Einträge in einer Datei überschreiben sich in der App nicht mehr gegenseitig
- **Logins mit 2FA verloren beim Import ihr Passwort aus dem Blick** — sie wurden zum Typ `totp`, dessen Ansicht in App und TUI kein Passwort zeigt. Solche Logins bleiben jetzt Typ `password`, und vorhandene `totp`-Einträge zeigen ihr Passwort
- **Neues 2FA-Secret behielt alte Optionen** — ersetzte ein Import das Secret, blieben Periode, Stellen und Algorithmus des alten stehen, und die Codes stimmten nicht mehr
- **App setzte Änderungen anderer Clients zurück** — das Bearbeiten-Formular las Name und URL aus einer Kopie im verschlüsselten Blob und speicherte sie wieder, nachdem CLI oder Import sie geändert hatten
- **App kürzte Geheimnisse beim Speichern** — Leerzeichen am Rand eines Passworts und der letzte Zeilenumbruch eines SSH-Keys gingen bei jedem Speichern verloren
- **CLI-Import führte kein Protokoll** — die Anfragen an den Job-Endpoint gingen an einen falschen Pfad, jeder Import meldete deshalb einen 404
- **CLI zeigte bei jedem Laufzeitfehler die komplette Hilfe** und gab die Meldung doppelt aus
- **Firefox-Version ließ sich nicht installieren** — Firefox lehnt `background.service_worker` ab und erwartet die Objektform von `content_security_policy`. In Firefox 159 laufen Hintergrundskript, Argon2-WASM und Fill-Box jetzt, nur das echte Symbolleisten-Popup ist noch ungeprüft
- **Extension-Popup ließ sich nicht scrollen** — lange Listen und Detailansichten wurden bei 600 Pixeln abgeschnitten
- **Auto-Lock „Never" konnte zur 15-Minuten-Sperre werden** — fehlte der Wert in `storage.sync` oder ließ er sich nicht lesen, galt der Standard. Die Extension merkt sich den Wert jetzt zusätzlich lokal, und ein Lesefehler sperrt nicht mehr
- **Webseiten konnten das Auto-Lock aushebeln** — fokussierte eine Seite ein Login-Feld, fragte die Extension den Sitzungsstatus ab, und das zählte als Aktivität. Normales Surfen setzte den Timer so ebenfalls zurück. Jetzt zählen dafür nur noch die eigenen Seiten der Extension
- **Älteste Version ließ sich beim Limit nicht wiederherstellen** — die Sicherung des aktuellen Stands löschte sie vorher, und die Anfrage endete mit 404
- **Große Dateianhänge konnten das Speichern in der Extension abbrechen** — die Base64-Kodierung lief in einen Stack-Überlauf
- **„Include symbols" im Extension-Popup hatte keine Wirkung** — der Server ignorierte das Feld
- **Box auf Registrierungsseiten versprach zu viel** — „Use & save" kündigte einen neuen Eintrag an, füllte aber nur das Feld. Der Button heißt jetzt „Use password"
- **Bearbeiten-Dialog brach mit eigenem SSH-Feld ab** — Flutter erlaubt kein verdecktes mehrzeiliges Feld. Das SSH-Feld ist jetzt verdeckt einzeilig und aufgedeckt vierzeilig
- **CLI verwarf beim Bearbeiten Daten, die sie nicht kennt** — `pwmgr update` las die Eintragsdaten in eine feste Struktur und schrieb nur deren Felder zurück. Dabei gingen der Typ eigener Felder (Passwort, SSH, Datei) samt Dateiname und MIME-Typ verloren, ebenso alles, was App oder Extension zusätzlich speichern. Die CLI behält solche Schlüssel jetzt unverändert, und `pwmgr get` zeigt Dateifelder mit Dateiname statt als Base64
- **CLI meldete `Entry '' saved`** — `pwmgr add` und `pwmgr totp add` nahmen den Namen aus der Antwort des Servers, die nur die ID enthält
- **Extension überschrieb beim Passwort-Update einen unlesbaren Eintrag** — konnte sie den vorhandenen Eintrag nicht laden, speicherte sie einen neuen Datensatz nur mit Benutzername und Passwort. Jetzt bleibt der Eintrag unverändert, und das Angebot zum Speichern bleibt stehen
- **Extension verschob Einträge in den Hauptordner** — beim Passwort-Update und beim Merken des SSO-Anbieters schickte sie den Ordner nicht mit, und der Server setzt ihn bei jedem Update neu
- **Ein Klick aufs Auge deckte alle Geheimnisse eines Eintrags auf** — in der Detailansicht von App und Extension teilten sich alle geheimen Felder einen einzigen Schalter. Wer ein eigenes Passwortfeld aufdeckte, sah auch das Passwort und alle anderen geheimen Felder im Klartext. Jedes Feld hat jetzt seinen eigenen Schalter. Das Extension-Popup zeigte eigene Felder vom Typ Passwort oder SSH außerdem immer unmaskiert an. Sie bleiben jetzt verborgen, bis man sie aufdeckt
- **Extension sperrte den Tresor schon nach rund 30 Sekunden Leerlauf** — die entschlüsselten Schlüssel lebten nur im Speicher des Service Workers und gingen mit ihm verloren, unabhängig von der eingestellten Auto-Lock-Zeit
- **Extension ließ sich nach einem gescheiterten Laden der Einträge nie wieder entsperren** — beim Entsperren wurde das erneuerte Refresh-Token erst nach dem Laden der Einträge gespeichert. Ging dabei etwas schief, lag ein vom Server bereits entwertetes Token im Speicher. Das neue Token wird jetzt sofort gespeichert. API-Anfragen erneuern ein abgelaufenes Access-Token selbst, Netzwerkfehler beim Erneuern sperren den Tresor nicht mehr, und ein vom Server abgelehntes Refresh-Token führt zum Login statt zu einem Entsperr-Bildschirm, der nicht mehr funktionieren kann. „Wrong master password" erscheint nur noch bei einem falschen Passwort, und das Popup wechselt zum Entsperren, sobald der Hintergrund gesperrt hat
- **Ausfüllen auf Flutter-Seiten scheiterte in Brave** — dort konnte der Klick in die Fill-Box dem Flutter-Feld doch den Fokus nehmen, und die Werte gingen verloren. Die Box hält den Fokus jetzt ab dem ersten Laden zurück (bisher erst nach ihrer Initialisierung). Ist er trotzdem weg, tippt die Extension das Feld erneut an und füllt beide Felder in das neu angelegte Eingabefeld
- **Web-App meldete alle Tabs ab** — erneuerten zwei Tabs gleichzeitig ihr Token, erhielt einer 401 und löschte den gesamten localStorage der Seite. Ein abgelehnter Refresh übernimmt jetzt ein inzwischen von einem anderen Tab gespeichertes Token, und Abmelden löscht nur noch die Schlüssel der App
- **Web-App: falsches Passwort beim Login** — der Fehler lief durch die Token-Erneuerung, löschte den Speicher und konnte bei einem zweiten angemeldeten Tab in einer Schleife enden. Login und Registrierung melden ihre Fehler jetzt direkt
- **Web-App: Entsperren nach dem Sperren schlug bei Konten ohne ML-KEM-Schlüssel fehl** — es meldete „falsches Master-Passwort", obwohl der Login mit demselben Passwort klappte. Die Meldungen beim Entsperren unterscheiden außerdem zwischen falschem Passwort und fehlenden oder unlesbaren lokalen Daten
- **Web-App: Auto-Lock beim Lesen und Tippen** — Tastatureingaben und Mausbewegungen ohne gedrückte Taste zählten nicht als Aktivität
- **Web-App: alter Fehler in der Eintragsliste** — nach einem erneuten Login stand weiter „Session expired" in der Liste. Einträge und Ordner laden jetzt bei Login, Entsperren und Abmelden neu, und der Fehlerzustand hat einen Retry-Knopf
- **Web-App: Abmelden mit abgelaufenem Access-Token** — der Server widerrief dabei das alte statt des gerade erneuerten Refresh-Tokens, sodass eine Sitzung aktiv blieb
- **Token-Refresh: parallele Erneuerung mit demselben Token** — der Server entwertete ein Refresh-Token sofort, wodurch die zweite von zwei gleichzeitigen Erneuerungen (zwei Tabs, Entsperren und Hintergrund-Refresh) mit 401 abgewiesen wurde. Ein erneuertes Token bleibt jetzt noch 30 Sekunden gültig. Ein Datenbankfehler beim Prüfen der Sitzung meldet 500 statt 401, und abgelaufene Sitzungen werden täglich aufgeräumt
- **Ausfüllen auf Flutter-Web-Seiten kam nicht an** — der Klick auf einen Eintrag in der Fill-Box nahm dem Flutter-Feld den Fokus. Flutter beendete daraufhin die Texteingabe, ignorierte die eingetragenen Werte und überschrieb sie beim nächsten Antippen mit leer. Auf Flutter-Feldern verhindert die Box den Fokuswechsel jetzt, Benutzername und Passwort kommen damit im Flutter-Formular an. Mit `AutofillGroup` (wie im Passbubble-Login) werden beide Felder sofort gefüllt. Ohne Gruppe legt Flutter das zweite Feld erst beim Antippen an; die Extension hält den Rest des gewählten Eintrags dafür 60 Sekunden bereit und füllt ihn beim nächsten Fokus ein. Die Box erscheint jetzt auch an einem Flutter-Benutzerfeld ohne Passwortfeld daneben, sofern es den Autofill-Hint `username`/`email` oder die E-Mail-Tastatur hat. Bei fokussiertem Passwortfeld einer `AutofillGroup` saß sie bisher in der linken oberen Ecke, jetzt sitzt sie unter dem Feld. Felder in Shadow-Roots älterer Flutter-Versionen werden ebenfalls erkannt
- **Token-Refresh schlug in derselben Sekunde wie die Token-Ausgabe fehl** — die JWT-Claims waren eine reine Funktion aus (User, Rolle, Typ, Zeitpunkt), und da `iat`/`exp` sekundengenau sind, kam bei zwei Ausgaben innerhalb einer Sekunde ein **byte-identischer** Refresh-Token heraus. Der kollidierte mit dem UNIQUE-Index auf `sessions.token_hash`, sodass `POST /auth/refresh` mit `500 failed to issue tokens` antwortete statt eine neue Session auszugeben — traf jeden Client, der direkt nach dem Login erneuert. Jeder Token bekommt jetzt eine eindeutige `jti`; der DB-Fehler dahinter wird zusätzlich geloggt statt nur als nacktes 500 zu erscheinen
- **Speichern-Erkennung auf Flutter-Web-/SPA-Logins** — der Save-Detector hörte nur auf native `submit`-Events, die SPAs nie feuern. Er snapshottet Zugangsdaten jetzt aus composed Input-Events (sieht auch Shadow-DOM-Felder wie in Flutter Web) und bietet das Speichern bei Enter, Mousedown außerhalb eines Textfeldes (vor dem Feld-Clearing der SPA) oder Seitenwechsel an — die Save-Bar erscheint damit beim **ersten** Klick auf den Login-Button
- **Fill-Overlay verdeckte den Login-Button** — das Vorschlags-iframe prüft seine Zielfläche jetzt per `elementsFromPoint` und klappt über das Feld, wenn darunter interaktive Elemente liegen; es folgt dem Feld bei Scroll/Resize, Klicks auf die Freifläche schließen es, und Outside-Dismiss läuft auf capture-`mousedown`, bevor die Seite den Klick verarbeitet
- **Passwort-Update via Save-Bar warf andere Eintragsfelder weg** — „Update existing" überschrieb den Datenblob mit nur Benutzername+Passwort; jetzt wird in die entschlüsselten Bestandsdaten gemergt, sodass TOTP-Secret, Notizen und `sign_in_with` erhalten bleiben
- **App-Edit verlor unbekannte Datenfelder** — der Bearbeiten-Screen der App trägt jetzt alle Felder, die das Formular nicht verwaltet (z.B. TOTP-Metadaten anderer Clients), beim Speichern unverändert weiter

- **Ausfüllen überschrieb getippte Passwörter mit nichts** — hatte der gewählte Eintrag kein Passwort, leerte die Extension beim Ausfüllen das Passwortfeld. Sie füllt jetzt nur, was der Eintrag hat
- **2FA-Codes in der iPhone-AutoFill bei `otpauth://`-Links** — manche Importe speichern das 2FA-Secret als ganzen `otpauth://`-Link. Die AutoFill-Extension bekam bisher diesen Link und konnte daraus keinen Code berechnen. Jetzt gibt ihr die App den reinen Schlüssel
### Security
- **Fill-Box nahm Nachrichten fremder Frames an** — eine Seite, die selbst eine Kopie der Extension-Seite einbettet, konnte dem Content-Script Nachrichten im Namen der Box schicken. Es nimmt jetzt nur noch Nachrichten aus dem Frame an, den es selbst geöffnet hat
- **Private Keys und 2FA-Secrets bleiben verborgen** — der Private Key von SSH-Einträgen und das Secret eigener 2FA-Felder standen in der Detailansicht im Klartext. In App und Extension sind sie jetzt maskiert, bis man sie aufdeckt
- **Wiederherstellen gab entfernten Empfängern ihren Schlüssel zurück** — das Wiederherstellen einer Version legte alle damaligen Schlüssel neu an, auch für Personen, denen der Zugriff inzwischen entzogen war
- **Server-Image vertraut „emSign ECC Root CA - G3" nicht mehr** — eMudhra hat im Oktober 2026 acht Zwischen-CAs gemeldet, deren private Schlüssel sich aus dem öffentlichen Zertifikat berechnen ließen; Mozilla hat die Root mit NSS 3.131.1 entfernt. Betroffen waren die ausgehenden TLS-Verbindungen des Servers (SMTP, S3). Das neu gebaute Image enthält ca-certificates 20261020-r0 und ein mit Go 1.26.10 kompiliertes Backend. Der Build führt außerdem `apk upgrade` aus, weil `apk add` die im Alpine-Basis-Image vorinstallierten Pakete wie `ca-certificates-bundle` nicht anhebt. Ein veraltetes Basis-Image kann den CA-Speicher damit nicht mehr zurückhalten

## [2.5.0] - 2026-06-21

### Added
- **Android System-Autofill** — Passbubble registriert sich als **System-Autofill-Dienst** und füllt Logins in anderen Apps und Browsern aus (Chrome, Samsung Internet u. a. via Compatibility-Mode). Da das hybride X25519 + ML-KEM-768-Verfahren nicht praktikabel in Kotlin läuft, **entschlüsselt die Flutter-App beim Entsperren** alle Einträge (über den neuen `/entries/full`-Endpoint) und übergibt fertige Zugangsdaten **at-rest-verschlüsselt** (EncryptedSharedPreferences) an den nativen Dienst; bei Lock/Logout wird die Brücke gewischt. Felderkennung über HTML-/`inputType`-Heuristik (statt nur `autofillHints`), markenkonformes Dropdown, plus Settings-Tile, dismissbares Vault-Banner und einmaliges Intro zum Aktivieren
- **Einstellungen als eigener Tab** — Settings ist jetzt ein eigener Eintrag in der Bottom-Navigation (`./settings`, 4 Tabs) statt hinter dem Vault-Zahnrad versteckt
- **`GET /api/v1/entries/full`** — Bulk-Endpoint, der alle Einträge des Nutzers inkl. `encrypted_data` und eigenem `entry_key` in einem Request liefert (Grundlage der Autofill-Brücke)

### Changed
- **Phosphor-Terminal-Redesign über alle Oberflächen** — CLI/TUI, Flutter-App (+ `/web`) und Admin-Panel sind an das Design der Browser-Extension angeglichen: grüne Akzente auf Beinahe-Schwarz, JetBrains Mono und Shell-Prompt-Sprache (`passbubble:~$ …`, `./vault`, `grep entries…`, Glyphs statt Emoji). Neue `docs/design-guidelines.md` als verbindliche Design-Referenz
- **Web nutzt automatisch die Origin als Server** — der `/web`-Build überspringt den Server-Auswahl-Screen und verbindet sich mit der ausliefernden Origin; Standalone-Builds (Mobile/Desktop) verlangen weiterhin die manuelle Eingabe
- Generierte Passwörter und kopierbare Felder werden in **JetBrains Mono** dargestellt, sodass `0` und `O` eindeutig unterscheidbar sind

## [2.4.0] - 2026-06-21

### Added
- **PIN-Schnellentsperrung auf allen Clients** — der Vault lässt sich nach dem ersten Master-Passwort-Login mit einer kurzen **PIN** wieder entsperren, ohne das volle Master-Passwort einzugeben. Der Master-Key wird dazu mit einem aus der PIN abgeleiteten Schlüssel **gewrappt** (Argon2id + AES-GCM) und nur lokal/gerätegebunden abgelegt; eine falsche PIN scheitert an der GCM-Tag-Prüfung. Implementiert in **CLI**, **Browser-Extension** (`pin-store`, PIN-Schritt im Master-Password-Prompt) und **Flutter** (Settings-Tile zum Einrichten/Entfernen), mit gemeinsamer Krypto in `shared-ts`
- **Post-Quantum Account-Upgrade (ML-KEM / Hybrid-KEM)** — bestehende Accounts können ihre Schlüssel auf das **hybride X25519 + ML-KEM-768**-Verfahren upgraden. Flutter nutzt dafür eine native FFI-Anbindung (mobile/desktop) bzw. ein WASM/JS-Bundle (Web); die **CLI** bekommt einen `upgrade-keys`-Befehl. Legacy-X25519-only-Einträge bleiben les-/entschlüsselbar, das Upgrade ist additiv und nicht-breaking
- **Biometrische Entsperrung (Android)** — der Vault kann per Fingerabdruck/Gesichtsentsperrung geöffnet werden (Settings-Tile + Unlock-Screen-Integration; `MainActivity`/Manifest-Anpassungen)
- **Lokale Import/Export-Jobs** — der Job-Fortschritt läuft jetzt über einen **lokalen Job-Runner** in der App (Runner/Messenger/Local-Job + Job-Detail-Sheet) statt über Server-Polling; das alte `job_polling_service` entfällt. Import/Export melden ihren Fortschritt direkt im Manage-Screen
- **Browser-Extension: In-Page-Save-Bar & Blocklist** — eine eingebettete **Save-Bar** bietet das Speichern erkannter Logins direkt auf der Seite an; in den Options gibt es eine **Blocklist-Sektion**, um Seiten von Autofill/Save-Prompts auszunehmen

### Changed
- Brand-Logo auf die **Vorhängeschloss-Variante** umgestellt (App- und Extension/E-Mail-Icon); das frühere `> _`-Terminal-Design bleibt als `icon-terminal.svg` / `icon-extension-terminal.svg` erhalten. Android-Launcher-Mipmaps werden jetzt per `make launcher-icons` aus dem SVG-SSOT gerendert und sind wie die übrigen Raster-Icons gitignored

## [2.3.0] - 2026-06-20

### Added
- **Match-Patterns direkt im Popup verwalten:** jede Eintragszeile hat neben „Details" einen **„+ Site"-Button**, der den **exakten** Host der aktuellen Seite zu den Autofill-Match-Patterns hinzufügt bzw. wieder entfernt (`✓ host`, kein Wildcard-Handling beim Add/Remove). Vorhandene Patterns lassen sich über einen **aufklappbaren „N match sites"-Bereich** anzeigen und einzeln (×) löschen. Die **Popup-Suche matcht jetzt auch Match-Patterns** — inkl. Wildcards (z. B. findet die Suche nach `gist.github.com` einen Eintrag mit `*.github.com`)
- **Autofill-URL-Matching wie Psono + Import der Match-Patterns:** Einträge haben jetzt ein eigenes, unverschlüsseltes Feld `match_patterns` (eigene DB-Spalte, durch alle Clients gereicht: Backend, shared-ts, CLI, Extension) für **mehrere Autofill-URL-Muster pro Eintrag**. Gematcht wird im Extension-Hintergrund ohne Entschlüsselung, mit **Host- und `*`-Wildcard-Mustern** (`github.com` → inkl. Subdomains, `*.github.com` → nur Subdomains, `host:port` → Port wird ignoriert); fehlt ein Muster, fällt der Matcher wie bisher auf das `url`-Feld zurück. **Psono-Import** übernimmt die `urlfilter`/`*_url_filter`-Werte als Match-Patterns — sowohl in der **CLI** (`pwmgr import -f psono`) als auch über eine neue **Import-Sektion auf der Options-Seite der Extension** (Psono-JSON hochladen, Einträge werden client-seitig verschlüsselt angelegt)

### Fixed
- **Autofill funktioniert jetzt überhaupt** — vorher tat sich auf Login-Seiten nichts. Mehrere Ursachen behoben:
  - **iframe-Logins** (Apple/SSO/Banken): das Content-Script lief nur im Top-Frame, das Passwortfeld steckt aber oft in einem cross-origin iframe (`idmsa.apple.com`). Jetzt `all_frames: true` → es läuft auch dort (der iframe-Host matcht den Eintrag per Subdomain-Regel).
  - **postMessage-Origin**: das im Seiten-Kontext laufende Content-Script schickte `FILL_MATCHES` mit der Seiten-Origin; das Fill-Iframe verwarf das (erwartete Extension-Origin) und blieb bei „No matching entries". Validierung jetzt über `event.source === window.parent` (Secrets weiterhin nur aus dem Background mit Session-Check).
  - **fokus-getriebenes Einblenden** statt präsenz-/mutationsgetrieben: die Box erscheint beim Fokussieren eines Login-Felds, verschwindet nach dem Ausfüllen / bei Klick daneben / mit Esc und blitzt nicht mehr in einer Endlosschleife auf.
  - **Terminal-Theme + Auto-Höhe**: das Fill-Fenster ist jetzt im App-Look (statt hell) und schrumpft auf Inhaltshöhe (kein weißer Kasten mehr darunter).
  - Suchfeld-Prefill und „+ Site" nutzen den **Host des Login-Frames** (also den iframe-Host, nicht die Top-Seite).
- **Weißer Hintergrund im Popup** behoben (`html`-Element hatte keine Hintergrundfarbe; nur `body` war dunkel).
- **Browser-Extension konnte von der Flutter-App erstellte Einträge nicht entschlüsseln** („Failed to load entry: hybrid-kem: encrypted key too short", und Autofill blieb leer). Die Flutter-App speichert Entry-Keys im **Legacy-X25519-only-Format** (`ephPub(32) || AES-GCM`, ~92 B), das die Go-Clients (CLI/Backend) per Fallback lesen — die TS-Krypto der Extension kannte aber **nur** das Hybrid-Format (X25519+ML-KEM, ~1180 B). `decryptDataKey` erkennt jetzt beide Formate (gespiegelt von `cli/internal/crypto`), sodass die Extension App-erstellte Einträge öffnen und ausfüllen kann
- **Browser-Extension: `Extension context invalidated`-Fehlerflut** (u. a. im Admin-Panel) behoben. Der `MutationObserver` des Content-Scripts feuerte nach einem Extension-Reload/-Update weiter `sendMessage` in einen toten Runtime und spammte bei DOM-intensiven Seiten den Service-Worker zu. Nachrichten laufen jetzt durch einen abgesicherten `safeSend`, der Observer/Listener abbaut, sobald der Kontext weg ist; der Observer ist zusätzlich **entprellt (300 ms)**

## [2.2.0] - 2026-06-20

### Fixed
- **Browser-Extension: Build, Einträge & lange URLs:** das Popup zeigte „No entries found", weil es den Vault mit leerem Such-Query lud (Backend liefert dafür bewusst `[]`) — geladen wird jetzt die volle Liste, gefiltert wird client-seitig. Lange URLs/Namen in der Liste werden **einzeilig mit „…" abgeschnitten** (Tooltip zeigt den vollen Wert) statt überzulaufen. Außerdem landeten die HTML-Entry-Points im Build unter `dist/<browser>/src/…` statt am Manifest-Pfad → die Extension ließ sich nicht laden; der Post-Build verschiebt sie jetzt korrekt
- **Browser-Extension: Content-Script lief gar nicht** (`Uncaught SyntaxError: Cannot use import statement outside a module`). MV3 injiziert `content_scripts` als **klassische** Scripts, Vite baute es aber als ES-Modul mit Shared-Chunks → der `import` in Zeile 1 warf sofort und Autofill/Save-Detection/Fill-Iframe waren komplett tot. Das Content-Script wird jetzt in einem **eigenen Vite-Build als selbst-enthaltenes IIFE** (`format: 'iife'`, `inlineDynamicImports`) gebaut, ohne `import`-Statements; Popup/Options/Background bleiben ESM (`type: module`)
- **Invitations im Admin-Panel widerrufbar/löschbar:** jede Zeile in der Invitations-Liste hat jetzt einen **REVOKE**-Button (mit Bestätigung), der die Einladung über den neuen Endpoint `DELETE /api/v1/admin/invitations/{id}` endgültig entfernt — der zugehörige Token kann danach nicht mehr eingelöst werden
- **Einladungs-E-Mails werden jetzt tatsächlich versendet:** der Admin-`POST /admin/invite`-Endpoint legte bisher nur die Invitation an und gab den Token zurück (manuelles Kopieren im Admin-Panel) — es ging **nie eine E-Mail raus**. Jetzt verschickt er (wenn SMTP konfiguriert ist) eine Einladungs-Mail mit Registrierungs-Link `…/web/#/register?token=…&email=…`; der Token bleibt als Fallback im Admin-Panel kopierbar, falls der Versand fehlschlägt
- **Registrierung per Einladungs-Link auto-befüllt:** der Register-Screen liest **Token und E-Mail aus den Query-Params** des Einladungs-Links und füllt die Felder vor; danach wird der Token **aus der Browser-URL entfernt** (History-API, nur Web), damit er nicht in Adressleiste/Verlauf/Lesezeichen hängen bleibt. Der Deep-Link überlebt zusätzlich den Start (wie die Share-Links)
- **Share-Popup überarbeitet:** Ablaufzeit wählbar (1 Tag / 7 / 30 / 90 Tage / 1 Jahr / **Never**), und der Link erscheint in einem **Terminal-Style-Feld** (grün auf schwarz, monospace) mit Copy-Button
- **Öffentliche Share-Links öffnen jetzt zuverlässig beim ersten Aufruf** (vorher: erst beim zweiten). Zwei Ursachen: (1) der Router wurde bei jeder Auth-Änderung neu erzeugt → jetzt eine stabile Instanz mit `refreshListenable`; (2) der **Splash-`MaterialApp` überschrieb auf Web das URL-Fragment auf `#/`** und zerstörte so den `/share/...`-Deep-Link, bevor der Router gebaut war. Die App initialisiert jetzt **vor** dem ersten `MaterialApp` (kein Splash-`MaterialApp` mehr) und schnappt sich die Start-URL ganz früh in `main()`, sodass der Deep-Link intakt bleibt
- **Einträge verschieben / Ordner beim Bearbeiten** — der Add/Edit-Screen hat jetzt einen **Ordner-Picker**; beim Speichern bleibt der Eintrag in seinem Ordner (vorher landete er beim Bearbeiten immer im Root) und lässt sich darüber verschieben
- **Share-Links:** der Share-Button im Eintrag-Detail ist jetzt **immer sichtbar** (entschlüsselt bei Bedarf automatisch); die **URL enthält den Host** (vorher fehlte er bei der Web-App); öffentliche Links **öffnen im Inkognito ohne Login** (Deep-Link überlebt den Splash); der **Eintragsname** erscheint in der Share-Liste
- **Mehrere Share-Links pro Eintrag/Ordner** wieder möglich: jeder „Create link" erzeugt einen **eigenständigen** Link mit eigenem Token, Ablauf und Zufallsschlüssel (z. B. 2× 7 Tage + 1× unbegrenzt nebeneinander). Vorher überschrieb die Server-Dedup-Logik einen bestehenden Link bei jedem Teilen — wodurch u. a. ein unbegrenzter Link verschwand, sobald man für denselben Eintrag einen kürzeren erstellte
- Flutter-App: **kein fälschliches „Session expired" mehr nach einem Server-Neustart**. Mehrere gleichzeitige Requests beim Resume lösten einen Refresh-Stampede aus (alle erneuerten mit demselben rotierenden Refresh-Token; die Verlierer löschten die frisch rotierte Session → Logout). Jetzt: **Single-Flight-Refresh** (nur ein Refresh gleichzeitig) und Logout **nur bei echter Token-Ablehnung** (401 vom Refresh-Endpoint); transiente Fehler (Neustart/Netz) lassen die Session bestehen und zeigen einen wiederholbaren Verbindungsfehler

### Added
- **Browser-Extension im Terminal-Look + Ordner-Browser:** Popup und Options-Seite teilen jetzt das durchgängige Terminal-Theme (Phosphor-Grün auf Schwarz, Monospace, eigenes transparentes, größer skaliertes Extension-Icon). Das Vault-Popup zeigt beim Öffnen **Ordner statt einer flachen Liste** und **sucht automatisch nach dem Host der aktuellen Seite** (Suchfeld vorbelegt, leeren → Ordner durchstöbern). Neuer **Logout** (Account-Bereich der Options-Seite, per Klick auf den `[Namen]` im Popup erreichbar) löscht Refresh-Token + Session vollständig — abgegrenzt vom reinen Lock. **In-Progress-Login bleibt erhalten**, wenn das Popup zwischendurch schließt (E-Mail/Passwort-Entwurf und 2FA-Schritt via `storage.session`)
- **Transaktions-E-Mails im Terminal-Look der App:** Verifizierung, Einladung und 2FA-Reset teilen sich jetzt ein gemeinsames, dunkles **Monospace-„Terminal-Fenster"** (Titelleiste mit Ampel-Punkten, Shell-Prompt `user@passbubble:~$ …`, eckiger grüner Button) mit den AppTheme-Farben (`#212121`/`#00E676`); der 2FA-Reset nutzt den roten Akzent. Das **echte, transparente Passbubble-Icon** (Water-Bubble + `> _`, rasterisiert aus `assets/svg/icon-extension.svg`) ist **inline per CID** eingebettet (`multipart/related`, `go:embed`) — es erscheint immer, auch wenn der Client Remote-Bilder blockiert, und ist nicht mehr das Flutter-Default-Icon
- **Share-Links in der CLI/TUI** (vorher nur Flutter): im Vault-Screen einen **Eintrag oder einen ganzen Ordner** markieren und mit `L` einen Zero-Knowledge-Link erzeugen — Ablauf wählbar (1 Tag / 7 / 30 / 90 Tage / 1 Jahr / Never). Ordner-Links bündeln alle direkt enthaltenen Einträge (wie in der Flutter-App). Das Ergebnis wird als **ASCII-QR-Code direkt im Terminal** plus voller URL angezeigt (und in die Zwischenablage kopiert). Der Link-Schlüssel lebt nur im URL-Fragment und erreicht den Server nie; identisches Format wie die Flutter-App, also vom Web-Viewer lesbar
- **QR-Code im Share-Dialog:** nach dem Erstellen eines Links wird zusätzlich ein **scanbarer QR-Code** (mit dem vollständigen Link inkl. Fragment-Key) über dem Terminal-Feld angezeigt
- **Root-Route leitet auf die Web-App um:** der nackte Host (`/`) redirectet jetzt direkt auf `/web/` (vorher 404/leer)
- **Web-App-Metadaten & Link-Vorschau:** aussagekräftige Beschreibung statt „A new Flutter project" (Manifest + `<meta description>`, Open-Graph/Twitter-Tags), Theme-Farbe an den Terminal-Look angepasst
- **Share-Viewer:** Passwort- und TOTP-Secret-Felder haben jetzt einen **Show/Hide-Button** (vorher nur maskiert ohne Aufdeckmöglichkeit)
- **Widerrufene Share-Links komplett entfernbar:** nach dem Widerruf bekommt der Eintrag in Manage → Shares einen **Remove-Button**, der den Link endgültig löscht (neuer Hard-Delete-Endpoint `DELETE /shares/links/{id}/permanent`); der Widerruf selbst bleibt ein Soft-Delete, damit der öffentliche Token sofort tot ist
- **Vault-Edit-Mode + Aktions-Sheet (Apple-Mail-Stil)** in der Flutter-App: **Long-Press** auf einen Eintrag öffnet ein Sheet mit **Share-Link / Verschieben / Duplizieren / Löschen**. Über das **Auswahl-Icon** in der AppBar startet der **Mehrfach-Auswahl-Modus** (Tippen markiert, „All" wählt alles); eine **untere Aktions-Leiste** wendet dieselben Aktionen auf alle markierten Einträge an. Verschieben re-parented die Einträge (Ziel-Ordner-Picker), Duplizieren re-verschlüsselt sie als „(copy)" im selben Ordner
- Flutter-App: **Release-Notes/Changelog werden als formatiertes Markdown gerendert** (Überschriften, Listen, **fett**, `code`, anklickbare Links) statt als Rohtext im Update-Screen
- **Account-2FA (TOTP) auf allen Plattformen** — der Login lässt sich mit einem zeitbasierten Einmalcode absichern. Zwei-Schritt-Login (Passwort → Code) über einen kurzlebigen `2fa_pending`-Token; Aktivieren/Bestätigen/Deaktivieren via Authenticator-App. **E-Mail-Reset**, falls der Authenticator verloren geht (Recovery-Link, nur nach erfolgreicher Passwortprüfung). Backend (`pquerna/otp`, Secret verschlüsselt at-rest), CLI (`account-2fa enable/disable` + Code-Schritt im Login mit Recovery-Option), Flutter (Code-Screen + Settings → Two-factor authentication) und Browser-Extension (Code-Schritt im Popup)
- **Share-Links (zero-knowledge)** — Einträge **und ganze Ordner** per Link teilen, ohne dass der Server den Inhalt sieht: der Payload wird mit einem Zufallsschlüssel verschlüsselt, der nur im URL-Fragment (`#…`) lebt. Optionales **Link-Passwort**, **maximale Aufrufzahl** und **Ablaufdatum**; Widerruf über Manage → Shares. Backend (Migration `share_links`, Handler) + Flutter (Erstellen im Eintrag-Detail bzw. in der Ordner-Ansicht, **öffentlicher Viewer** unter `/share/{token}`, Listen/Widerrufen)
- **Import/Export-Job-Ledger** — server-seitige Fortschritts-Verfolgung (verarbeitet/erstellt/aktualisiert/übersprungen/fehlgeschlagen) mit geräteübergreifender Sichtbarkeit (`POST/GET/PATCH /jobs`); der Flutter-Import legt den Job an und finalisiert ihn mit den Zählern
- Browser-Extension **Autofill-MVP**: **Zugangsdaten speichern** (erkennt einen Login auf einer Seite ohne passenden Eintrag und bietet im Popup einwilligungsbasiert an, ihn zu speichern), **manuelles Anlegen** im Popup (mit Passwort-Generator), **Detail-Ansicht** mit Passwort-Reveal/Copy und **TOTP-Code-Anzeige** (live, RFC 6238), sowie generierte **Icons** (16/48/128) — Chrome- und Firefox-Build erzeugen ein vollständiges Paket
- Settings: **konfigurierbares Auto-Lock-Intervall** in CLI und Flutter-App. CLI: im Settings-Screen mit Taste `t` durch die Presets (Off/1/5/10/15/30/60 Min) schalten, Wert wird in der Config gespeichert. Flutter-App: Settings → **Auto-lock** öffnet eine Auswahl; die App sperrt den Vault jetzt überhaupt erst bei Inaktivität (Standard 10 Min) und kehrt zum Entsperr-Screen zurück. `0`/`Off` deaktiviert das Auto-Lock
- Flutter-App: **„Lock vault"** im Settings-Screen funktioniert jetzt (löscht die privaten Schlüssel aus dem Speicher und führt zum Entsperr-Screen) statt nur eine Snackbar zu zeigen

## [2.1.0] - 2026-06-19

### Added
- CLI TUI: **Ordner-Navigation** als Drill-down wie die Flutter-App — Root zeigt Unterordner zuerst, dann Einträge; Enter/→ geht hinein, Esc/← wieder hinaus; Breadcrumb im Titel
- CLI TUI: **Sortierung** nach Name, Erstell-, Änderungsdatum und URL — per Tasten (`s` Feld, `S` Richtung, `f` Ordner-zuerst) oder Overlay-Menü (`o`); Einstellung wird in der Config gespeichert
- CLI TUI: **Ordner-CRUD** — neu (`n`), umbenennen (`e` auf Ordner), löschen (`d`, mit Schutz gegen das Löschen nicht-leerer Ordner) sowie Eintrag in Ordner **verschieben** (`m`)
- CLI TUI: **Login / Registrierung / Entsperren / Sperren / Abmelden direkt in der TUI** — kein vorheriges `pwmgr login` mehr nötig; Auth-Gate beim Start
- CLI TUI: **Auto-Lock** bei Inaktivität (Standard 10 Min) sperrt den Vault und kehrt zum Entsperr-Screen zurück
- CLI TUI: **Settings-Screen** (`.`) mit Account-/Serverinfo, Lock, Logout und **konfigurierbaren Keybindings** (umbinden, mit Esc unbinden, persistiert)
- CLI TUI: **Suche/Filter** (`/`) über alle Ordner hinweg (Name + URL)
- CLI TUI: **Quick-Copy** aus der Liste — Passwort (`y`) und Username (`u`) ohne Detailansicht; Zwischenablage wird nach 20 s automatisch geleert
- CLI TUI: **Hilfe-Overlay** (`?`) zeigt die aktuelle Tastenbelegung
- **Import: Original-Daten** (`created_at`/`updated_at`) werden übernommen statt auf den Import-Zeitpunkt gesetzt — für Psono (`create_date`/`write_date`), Bitwarden (`creationDate`/`revisionDate`), 1Password 1PUX (`createdAt`/`updatedAt`) und KeePass (Times). Backend akzeptiert die Felder beim Anlegen (`COALESCE(..., NOW())`). Greift in Flutter-App **und** CLI
- **CLI-Import: Ordner** werden jetzt berücksichtigt — Psono-Ordnerbaum, Bitwarden-Ordner (`/`-verschachtelt), KeePass-Gruppen und 1Password-Vaults werden angelegt und Einträge zugeordnet (vorher landete alles im Root)
- TOTP: Secrets werden robuster normalisiert — `otpauth://`-URLs (Periode/Stellen/Algorithmus aus der URL), mit Leerzeichen/Bindestrichen gruppierte sowie kleingeschriebene base32-Secrets werden akzeptiert

### Changed
- CLI: Die TUI lädt Einträge + Ordner jetzt direkt über den Vault (statt nur über den Keyring-Shim) und führt `created_at` / `updated_at` sowie `folder_id` bis in die Liste durch

### Fixed
- CLI Vault: `UpdateEntry` überschrieb beim Bearbeiten ungewollt die Ordnerzuordnung (Backend setzt `folder_id` immer) — der bestehende Ordner wird jetzt beibehalten; neue `MoveEntry`-Methode für gezieltes Verschieben
- CLI: `ListAllDecrypted` lieferte immer eine leere Liste (Metadaten ohne Entschlüsselung) → Import-Duplikatprüfung griff nie (Re-Importe erzeugten Dubletten) und `pwmgr export` exportierte nichts. Einträge werden jetzt korrekt entschlüsselt

## [2.0.23] - 2026-06-19

### Added
- CLI TUI: Mausklick-Support — Eintrag anklicken öffnet direkt die Detailansicht (`tea.WithMouseCellMotion`)
- CLI TUI: Zwischenablage-Kopie via `c`-Taste in der Detailansicht (wl-copy / xclip / xsel)
- CLI TUI: Listenscrolling — bei mehr Einträgen als Terminalzeilen wird gescrollt, mit Scroll-Indikator
- CLI TUI: Formularbreiten passen sich dynamisch an die Terminalbreite an (kein hartkodiertes `Width(40)` mehr)

### Fixed
- CLI TUI: Detailbox und Inhaltsboxen hatten hartkodierte Breite 50 — jetzt responsiv (`m.width - 8`)
- CLI TUI: Hilfetext war eine lange, schwer lesbare Zeile — jetzt zwei kompakte Zeilen
- CLI TUI: Toter `a`-Shortcut (verwirrende Status-Message) entfernt; `p` und `t` sind jetzt direkte Shortcuts
- CLI Crypto: `DecryptDataKey` konnte Einträge, die mit der Flutter-App erstellt wurden, nicht entschlüsseln (`encrypted key too short`). Die Flutter-App nutzt X25519-only mit rohem Shared Secret (kein HKDF, kein ML-KEM). `DecryptDataKey` erkennt jetzt automatisch das Format anhand der Länge und fällt auf den Legacy-Pfad zurück

## [2.0.17] - 2026-06-18

### Added
- Register form: live password strength bar (rot → orange → gelb → grün) mit Häkchen-Liste; erzwingt min. 12 Zeichen, min. 1 Zahl und min. 1 Sonderzeichen

### Fixed
- Release workflow: `download-artifact` filtert jetzt auf `{cli-*,flutter-*}`; das interne Docker Build Cloud Artifact (`*.dockerbuild`) hat den Release-Job nach 5 Retries zum Absturz gebracht

### Changed
- CI/Release: pub-Package-Cache zu `ci.yml` und allen Release-Build-Jobs hinzugefügt; Go-Modul-Cache-Pfad im `release.yml` Test-Job ergänzt; Linux Flutter-Build auf `awalsh128/cache-apt-pkgs-action` umgestellt

## [2.0.13] - 2026-06-18

### Added
- Email verification on registration: set `SMTP_HOST` (+ optional `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `SMTP_FROM`, `APP_BASE_URL`) to require users to click a one-time link before their account is activated. Omitting `SMTP_HOST` preserves the previous auto-activate behaviour.
- New endpoint `GET /api/v1/auth/verify-email?token=…` — validates token, activates account, returns a browser-friendly HTML confirmation page.
- Login now returns HTTP 403 with `"email not verified — check your inbox"` when the account is still in `pending` state.
- DB migration `000002_email_verification` adds the `email_verification_tokens` table.
- [Mailpit](https://github.com/axllent/mailpit) added to the dev Docker Compose stack (`make up`) — pre-wired as SMTP backend so email verification works out of the box. Web UI at `http://localhost:8025`.

## [2.0.12] - 2026-06-18

### Fixed
- Flutter: `deriveMasterKey` tests timed out on CI (30s limit) — pass minimal Argon2id params (`memory=1024, iterations=1`) in unit tests; production hardness unchanged

## [2.0.11] - 2026-06-18

### Fixed
- CLI: `GetTimeRemaining` off-by-one — returned `period` (30) instead of 0 when `now % period == 0`, causing `TestGetTimeRemaining` to fail

### Changed
- `CLAUDE.md`: add mandatory pre-commit/pre-tag checklist (backend + CLI `-race` + flutter)

## [2.0.10] - 2026-06-18

### Added
- `deploy.sh` — fully automated server deployment script: pulls compose file, generates secrets, starts Docker stack, configures nginx vhost, obtains Let's Encrypt cert via certbot, downloads CLI binary
- `nginx/passbubble.conf` — nginx vhost template (TLS, HSTS, proxy_pass, SSE support)
- `docker-compose.server.caddy.yml` — preserved Caddy variant for fresh servers without existing reverse proxy

### Changed
- `docker-compose.server.yml`: remove Caddy service, bind backend to `127.0.0.1:8765` only (nginx handles TLS on the host)

### Fixed
- `deploy.sh`: use `maybe_sudo` helper — works as both root and sudoer
- `deploy.sh`: gracefully skip CLI download if GitHub release binary not yet available
- `deploy.sh`: read `DOMAIN`/`ADMIN_EMAIL` from existing `.env` on re-runs (no re-prompt)

## [2.0.9] - 2026-06-18

### Fixed
- CI: remove Flutter Windows build — `local_auth_windows` incompatible with MSVC 14.51 (VS 18)
- CI: fix DockerHub image name `gerry3010/passbubble-server` → `gerre01/passbubble-server` in all workflows and docs

## [2.0.8] - 2026-06-18

### Fixed
- Flutter: upgrade `local_auth` 2.3 → 3.0 to fix Windows MSVC 14.51 C++ experimental-coroutine build error in `local_auth_windows`
- Flutter: migrate `AuthenticationOptions(biometricOnly: true)` → `biometricOnly: true` (new `local_auth` 3.0 API)

## [2.0.7] - 2026-06-18

### Performance
- Docker: use `--platform=$BUILDPLATFORM` + `GOARCH=$TARGETARCH` for Go and Flutter builder stages — replaces QEMU emulation with native cross-compilation, cutting arm64 build time from ~10 min to ~1 min

## [2.0.6] - 2026-06-18

### Fixed
- CI: fix Docker build context (`context: .` + `file: backend/Dockerfile`) so `flutter_app/` is available during the image build

## [2.0.5] - 2026-06-18

### Fixed
- CLI: resolve 17 golangci-lint issues (errcheck: defer Close/Remove/ReadFull, staticcheck: De Morgan's law)
- Flutter: fix deprecated API usage in export/import tabs (`value`→`initialValue`, `activeColor`→`activeThumbColor`, `withOpacity`→`withValues`)

## [2.0.4] - 2026-06-18

### Fixed
- CI: upgrade `golangci-lint-action` v6 → v7 (v6 rejects golangci-lint v2.x)
- CI: Go version 1.24 → 1.26 to match `go.mod` (backend + CLI)
- Flutter: add missing `PbBottomNav` widget (`shared/widgets/bottom_nav.dart`)
- Flutter: add missing `job_polling_service.dart` (`runningJobsProvider`)
- Flutter: add `JobResponse`, `MySharesResponse`, `ShareLinkResponse`, `DirectShareResponse` to `models.dart`
- Flutter: add `listJobs`, `listMyShares`, `revokeShareLink`, `revokeEntryShare`, `revokeFolderShare` to `ApiClient`

## [2.0.3] - 2026-06-18

### Fixed
- CI: pin Flutter to `3.44.0` (Dart 3.10) — wildcard `3.44.x` fell back to cached `3.32.8`
- CI: restore `sdk: ^3.10.0` Dart constraint in `pubspec.yaml` (correct for Flutter 3.44.0)

## [2.0.2] - 2026-06-18

### Fixed
- CI: update GitHub Actions to Node.js 24 compatible versions (checkout v6, docker/* actions v4/v4/v4/v6/v7)
- CI: add `libsecret-1-dev` to Linux Flutter build dependencies (required by `flutter_secure_storage_linux`)
- CI: remove unused `assets:` declaration from `pubspec.yaml` (caused build warning on Windows and Docker)

## [2.0.1] - 2026-06-18

### Fixed
- CI: upgrade Flutter from 3.32.x to 3.44.x to satisfy the `sdk: ^3.10.4` Dart constraint declared in `pubspec.yaml`

### Added
- `docker-compose.server.yml` — standalone production compose file using the DockerHub image (no source or Go needed on the server)
- `docs/server-deployment.md` — full server setup, update, and pitfall guide

## [2.0.0] - 2026-06-16

### Changed
- **Breaking: full architecture rewrite to a self-hosted client/server monorepo.** The single-binary, system-keyring-backed CLI is replaced by:
  - `backend/` — Go REST API server (PostgreSQL + Redis), with end-to-end encryption (X25519 + ML-KEM-768 hybrid KEM, AES-256-GCM, Argon2id) so the server never sees plaintext
  - `cli/` — Go CLI/TUI (`pwmgr`) acting as an API client, with all crypto performed client-side
  - `flutter_app/` — Flutter app serving the web UI (`/web/*`) and admin panel (`/admin/*`), embedded into the backend binary at build time
- Added multi-user support: invitations, sharing, folders, admin roles
- Added Docker Compose deployment (`./setup.sh`) with first-run bootstrap admin registration
- Removed the old GNOME-Keyring/system-keychain storage backend, the standalone single-binary CLI source (`cmd/`, `internal/`, `pkg/`), and associated build artifacts (`build/`, `dist/`) — superseded by the new monorepo layout

## [1.0.0] - 2025-10-09

### Added
- Initial release of the Password Manager Go Edition
- Complete rewrite from Bash to Go with modern architecture
- Interactive Bubble Tea TUI with beautiful interface
- Secure password storage using system keyring (GNOME Keyring, Keychain, Credential Manager)
- TOTP 2FA support with live code generation and visual countdown
- Advanced password generation with multiple types (strong, memorable, passphrase)
- Encrypted backup and restore functionality with GPG support
- Cross-platform compatibility (Linux, macOS, Windows)
- Comprehensive CLI interface with all password management operations
- Search and organization capabilities
- Real-time TOTP code refresh with visual progress indicators

### Fixed
- **Critical**: TOTP progress bar auto-refresh functionality
  - Fixed timer continuation issue where progress bar would stop updating
  - Progress bar now properly counts down from 30 to 0 automatically
  - TOTP codes refresh seamlessly when countdown expires
  - Implemented proper Bubble Tea command batching for smooth UI updates

### Technical Details
- Built with Go 1.21+ and modern dependencies
- Uses Cobra for CLI framework and Bubble Tea for TUI
- Secure keyring integration via zalando/go-keyring
- TOTP implementation using pquerna/otp library
- Comprehensive test coverage for all core functionality
- Cross-platform build system with release automation

### Migration from Bash Version
- All Bash functionality preserved and enhanced
- Improved performance and reliability
- Better error handling and user experience
- Backward compatible with existing password entries
- Enhanced security with proper secret handling

### Documentation
- Comprehensive README with installation and usage instructions
- Inline help and examples for all commands
- Architecture documentation and development guide
- Security best practices and recommendations

### Dependencies
- github.com/charmbracelet/bubbletea (TUI framework)
- github.com/charmbracelet/lipgloss (TUI styling)
- github.com/spf13/cobra (CLI framework)
- github.com/zalando/go-keyring (secure storage)
- github.com/pquerna/otp (TOTP implementation)
- github.com/spf13/viper (configuration management)