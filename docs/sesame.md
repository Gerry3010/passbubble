# sésame-Freigaben in der App

sésame (`~/Sync-Projekte/GO-Projekte/sesame`, Relay `https://sesame.geraldhofbauer.net`) holt
Secrets für Programme auf Gerrys Servern. Ein Feld einer Anfrage kann auf ein Feld in Passbubble
verweisen, etwa „Stripe live → Secret Key“. Die Passbubble-App liefert es: Sie entschlüsselt den
Eintrag, verschlüsselt genau dieses Feld per HPKE an den Schlüssel des Zielprogramms und gibt mit
Gerrys sésame-Passkey frei. Der Entwurf dazu steht in sésame `docs/draft-passbubble.md`
(Variante A), das Protokoll in sésame `docs/protokoll.md`.

## Ablauf

1. sésame schickt einen Push, die sésame-Seite zeigt „In Passbubble öffnen“ mit dem Link
   `passbubble://open/sesame/<anfrage-id>`.
2. Der Router macht daraus `/sesame/<anfrage-id>`; ist der Tresor gesperrt, kommt die App nach dem
   Entsperren dorthin zurück.
   Jede App und jede Website kann einen `passbubble://`-Link öffnen. Deshalb führt der Router nur
   diese Form auf eine Seite, jeder andere Link landet in der Eintragsliste.
3. `SesameRequestScreen` lädt die Anfrage (`GET /api/app/secrets/<id>`), prüft den Fingerprint des
   Zielschlüssels selbst, entschlüsselt nur Einträge, deren Name oder ID passt, und zeigt je Feld
   den Treffer mit Länge und den letzten vier Zeichen.
4. „Approve with passkey“: HPKE an das Ziel mit der aad `sesame/secret/v2` (samt Eintrags-ID und
   Feld), dann die Challenge über `sesame/fill/v1`, Passkey für die RP `sesame.geraldhofbauer.net`
   über den Channel unten, `POST /api/app/secrets/<id>/fill`.
5. Die App merkt sich den Fingerprint des Ziels im Schlüsselbund (`sesame_target_pins`) und warnt,
   wenn er sich ändert.

Kanonische Form und HPKE stehen in `lib/core/sesame/`, getestet gegen Kopien der sésame-Vektoren in
`test/fixtures/sesame/`. Ändert sésame seine Vektoren, werden die Kopien erneuert.

## Was iOS dafür braucht (Mac-Claude)

- **URL-Schema** `passbubble` in `CFBundleURLTypes` und `FlutterDeepLinkingEnabled = true` in
  `ios/Runner/Info.plist`, damit der Link aus sésame die App mit dieser Route öffnet.
- **Associated Domains** im Runner: `webcredentials:sesame.geraldhofbauer.net`. sésame liefert dazu
  `/.well-known/apple-app-site-association` mit `ND9MT2PP6B.net.geraldhofbauer.passbubble`.
- **Channel** `net.geraldhofbauer.passbubble/sesame_passkey`, Methode `getAssertion`:
  - Argumente: `rpId` (String), `challenge` (base64url ohne Padding), `allowCredentials`
    (Liste base64url, leer = jeder auffindbare Passkey der RP).
  - `ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier:)` mit
    `userVerificationPreference = .required`.
  - Ergebnis: `credentialId`, `clientDataJSON`, `authenticatorData`, `signature`, `userHandle`, alle
    base64url ohne Padding. Abbruch wird zu Code `cancelled`, alles andere zu `failed`.

Solange das fehlt, meldet die App „unsupported“. Zum Prüfen gibt es in Debug-Builds unter
Einstellungen „sésame passkey probe“: Sie meldet sich mit dem nativen Passkey bei sésame an und zeigt,
welche Origin iOS in `clientDataJSON` schreibt.
