# Famio

<p align="center">
  <img src="https://raw.githubusercontent.com/Dasevo-Digital/Famio/main/app/assets/icon/app_icon.png" width="112" alt="Famio App-Symbol">
</p>

<p align="center">
  Familien-Organizer mit eigenem Sync-Server – privat, offlinefähig und für
  alle Geräte der Familie.
</p>

Famio läuft auf Android, iOS, macOS, Windows und Linux sowie im Browser
und in der Seitenleiste von Home Assistant. Der Server
läuft als Home-Assistant-Add-on oder eigenständig mit Docker bzw.
Proxmox-LXC.

Der Quellcode ist einsehbar, aber **nicht Open Source**: Der Projektcode steht
unter der [PolyForm Strict License 1.0.0](https://github.com/Dasevo-Digital/Famio/blob/main/LICENSE) (© 2026 Dasevo Digital
und superkuh). Erlaubt sind die nichtkommerzielle Nutzung der App und das
Prüfen des Quellcodes; Kopieren, Ändern, Weitergeben und jede kommerzielle
Nutzung sind ohne gesonderte schriftliche Genehmigung nicht gestattet. Hinweise zu
Komponenten und Daten Dritter in
[THIRD_PARTY_NOTICES.md](https://github.com/Dasevo-Digital/Famio/blob/main/THIRD_PARTY_NOTICES.md). Für selbst gehostete
Installationen gelten die [Datenschutzinformationen](https://github.com/Dasevo-Digital/Famio/blob/main/docs/datenschutz.md); der
jeweilige Betreiber muss darin seine eigene Kontaktstelle ergänzen. Wer Famio
für andere Familien betreibt, auch nur für Freunde, findet seine Rechte und
Pflichten unter [Famio für andere Familien betreiben](https://github.com/Dasevo-Digital/Famio/blob/main/docs/betrieb-fuer-andere.md).

Famio ist kostenlos und ohne Werbung. Wer die Entwicklung unterstützen
möchte, kann das über [Ko-fi](https://ko-fi.com/superkuh86) tun. In der App
steht der Link unter Einstellungen → Über, nur für Erwachsene. Builds für
App-Stores lassen ihn mit `--dart-define=FAMIO_STORE=true` weg, weil Apple
und Google Trinkgeld nur über die eigene Bezahlung erlauben.

## Ein Blick in Famio

<p align="center">
  <img src="https://raw.githubusercontent.com/Dasevo-Digital/Famio/main/docs/screenshots/dashboard.png" width="74%" alt="Famio Familien-Dashboard auf dem Desktop">
  <img src="https://raw.githubusercontent.com/Dasevo-Digital/Famio/main/docs/screenshots/tasks-mobile.png" width="24%" alt="Famio Aufgabenansicht auf dem Smartphone">
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/Dasevo-Digital/Famio/main/docs/screenshots/calendar.png" width="74%" alt="Famio Kalender auf dem Desktop">
</p>

*Die Screenshots zeigen ausschließlich anonymisierte Demo-Daten.*

## Funktionen

| Modul | Stand |
|---|---|
| Start-Übersicht (Familien-Dashboard) | ✅ |
| Ohne Server: Famio nur auf diesem Gerät, verschlüsselt, mit Profilen für die Familie und einer Sicherung mit Passwort (zum Ausprobieren oder allein; ohne Chat, Standort, SOS-Alarm an die Familie, Abgleich mit anderen Geräten und Verbindungen zu anderen Diensten) | ✅ (Apps, nicht im Browser) |
| Ohne Server automatisch sichern: beim Öffnen von Famio jede Woche eine verschlüsselte Sicherung in einen Ordner eigener Wahl (auch in einer Cloud); die drei neuesten je Gerät bleiben, jede neue wird im Ordner geprüft, bevor eine alte geht (optional, Einstellungen → Famio ohne Server) | ✅ (Apps; Linux nur mit Schlüsselbund) |
| Suche über alle Bereiche, offline auf dem Gerät | ✅ |
| Server-Verwaltung → Bereiche: ganze Bereiche und einzelne Kacheln der Startseite für die Familie ein- und ausblenden | ✅ |
| Schnell eintragen auf der Startseite: aus „Donnerstag 16 Uhr Kinderarzt“, „morgen Müll rausbringen“ oder „in 3 Tagen Paket abholen“ wird ein Termin- oder Aufgaben-Entwurf, der im Editor geprüft wird; kann der Text zwei Tage meinen („nächsten Donnerstag“), fragt Famio nach (Deutsch, Englisch, Spanisch, auf dem Gerät) | ✅ |
| Familien-Eingang für noch unsortierte Texte, Links, Fotos und Scans; später als Aufgabe, Termin, Notiz, Dokument oder Einkauf einsortieren | ✅ |
| E-Mail-Eingang: Der Server holt Mails freigegebener Absender (Schule, Kita, Praxis, Verein) aus einem eigenen Postfach (IMAP) mit Text und Anhängen in den Familien-Eingang, im Namen des zugeordneten Mitglieds (optional, Server-Verwaltung) | ✅ |
| Kurze Tour durch die wichtigsten Bereiche für neue Mitglieder (optional, je Rolle, jederzeit unter Einstellungen) und ein Tipp beim ersten Besuch jedes Bereichs (abschaltbar) | ✅ |
| App-Updates über den eigenen Server (Android, Windows, Linux; signiert) | ✅ |
| Aufgaben (fällig, eine oder mehrere zuständige Personen, wer sie sieht, Erinnerung, Wiederholung, Checkliste, Fotos und Dateien wie PDFs) | ✅ |
| Einkaufslisten (Gänge, Vorlagen, Fehlbestände aus PreppSuite übernehmen; je Liste einstellbar, wer sie sieht – ihre Einträge sieht dann auch niemand sonst, auch nicht über CalDAV, Bring! oder Home Assistant) | ✅ |
| Abgleich von Aufgaben und Einkaufslisten mit Bring! und Microsoft To Do (optional) | ✅ |
| Kalender mit Wiederholungen, bis zu fünf Erinnerungen je Termin (z. B. einen Tag und eine Stunde vorher), Google/Apple-Abos, Import von Kalenderdateien (.ics, Serien bleiben Serien; „Öffnen mit Famio“ aus Mail und Dateien auf allen Geräten); „Wann haben alle Zeit?“ findet gemeinsame freie Zeiten | ✅ |
| CalDAV: Kalender-Apps bearbeiten Famio-Termine, Erinnerungs-Apps Aufgaben und Einkaufslisten; Abgleich mit Google, iCloud & Co. | ✅ |
| Kalender vom Handy als „Belegt“, etwa von der Arbeit: Übertragen werden nur die Zeiten, nie Titel, Orte oder Teilnehmer; „Wann haben alle Zeit?“ rechnet damit | ✅ (Teilen: Android, iOS) |
| Standort: Familienkarte, Orte mit Benachrichtigung, Geschäfte (wer ankommt, bekommt die offene Einkaufsliste), „Bin unterwegs“ mit geschätzter Ankunft (ohne fremden Routing-Dienst), „Ankunft erwarten“ (Hinweis, wenn jemand bis zur Uhrzeit nicht angekommen ist), einstellbarer Verlauf | ✅ (Teilen: Android, iOS) |
| Familienchat + Einzelchats mit Fotos (aus der Galerie bis zu zehn auf einmal) und Dateien | ✅ |
| Dokumente mit Sichtbarkeit pro Dokument und Ablauf-Erinnerung, optional aus Paperless-ngx; Briefe und Formulare mit der Kamera als PDF scannen (Ränder werden erkannt) | ✅ (Scannen: Android, iOS) |
| Kinder: Meilensteine von der Geburt bis ins Erwachsenenalter (Sinne, Bewegung, Sprache, Denken, Miteinander, Selbstständigkeit, Körper mit Fontanellen und Zähnen, Pubertät nach Geschlecht), Entwicklungsphasen mit Erklärung, U1–J2 und STIKO-Impfungen abhaken, Erinnerungen, WHO-Wachstumskurven, Fußlänge | ✅ |
| Baby-Protokoll: Stillen, Fläschchen, Getränke, Schlaf, Spaziergänge, Windeln (Pipi, Kacka, Stuhl mit Menge, Beschaffenheit und Farbe), Fotos an Einträgen, Fieber, Medikamente mit Timern und Diagrammen, Wochen- und Monatsübersicht mit Getränken nach Art | ✅ |
| Bericht für den Arzt: Protokoll eines Zeitraums (3 bis 30 Tage oder frei gewählt) als PDF mit Fieber pro Tag, Medikamentengaben aus Protokoll und Medikamentenplan (Pläne, die im Editor für das Kind gewählt wurden, ältere bei genau gleichem vollem Namen), Symptomen, Windeln und Stuhl, Schlaf, Essen und Trinken, Wachstum, Vorsorge und Notizen; ein Timer, den niemand gestoppt hat (älter als 12 Stunden), zählt keine Zeit und steht als „nicht beendet“ darin; Teile abwählbar, entsteht auf dem Gerät (nur Erwachsene) | ✅ |
| Notfall-Seite pro Kind (offline) und Familienkontakte | ✅ |
| Land der Familie (Deutschland, Österreich, Schweiz): Notruf- und Beratungsnummern, Feiertage je Bundesland oder Kanton, in Österreich die Schulferien; außerhalb Deutschlands keine deutschen Fristen für U-Untersuchungen, Impfungen und Mutterschutz | ✅ |
| Geburtstage (Mitglieder, Kinder, Kontakte) im Kalender mit Erinnerung | ✅ |
| Wetter & Kleidungstipps pro Kind (Open-Meteo, opt-in) | ✅ |
| Schwangerschaft: SSW, Termine, Checklisten, Wehen-Timer | ✅ |
| Essen: Rezepte (Import von Webseiten samt Foto, auf Android, iPhone und iPad auch per „Teilen an Famio“, bei Links von Rezeptseiten als erste Wahl, überall aus dem Familien-Eingang), Kochmodus (Schritt für Schritt, Bildschirm bleibt an, Timer aus den Schritten), Wochenplan, Zutaten auf die Einkaufsliste, Nährwerte pro Portion (Open Food Facts, opt-in) | ✅ |
| Finanzen: Haushaltsbuch mit Limits, nur für ausgewählte Mitglieder, Kontoauszug-Import (CSV, CAMT); Gehalt ab dem 15. zählt für den Folgemonat, je Buchung änderbar; optional Abos im Blick (Kosten pro Monat und Jahr, nächste Zahlungen, Erinnerung vor der Abbuchung) | ✅ |
| Stundenplan als eigener Bereich, sobald ein Kind im Schulalter ist (in der Server-Verwaltung abschaltbar): alle Kinder mit ihrem nächsten Schultag auf einen Blick, Woche mit Raum, Lehrkraft und Sachen zum Mitbringen; Ausfall, Vertretung und freie Tage nur für den einen Tag; Plan von Geschwistern übernehmen, neues Schuljahr beginnen; Schulranzen-Check am Vorabend, nicht vor Ferien, Feiertagen und freien Tagen | ✅ |
| Jahresrückblick: Zahlen, Meilensteine, Reisen, Fotos aus dem Chat, Ämter; als PDF | ✅ |
| PhotoVault: „Heute vor einem Jahr“ und Wandanzeige mit Fotos aus PhotoVault, Chat-Fotos als Beiträge an einen Link, Geburtstage aus dem Stammbaum (nur was noch nirgends steht) | ✅ |
| Ämter mit Punkten und Rotation, Belohnungen, Taschengeld-Konto; Urlaubsmodus für alle sowie persönliche Abwesenheiten mit optionaler Vertretung für Aufgaben und Ämter | ✅ |
| Routinen für Kinder (Morgen/Abend-Checklisten mit Bildern) | ✅ |
| Rollen: Erwachsen, Kind, Gast (Großeltern/Babysitter mit eingeschränkter Sicht); vor dem Speichern zeigen Termine, Aufgaben, Notizen, Dokumente und Gesundheitsdaten, wer den Eintrag sehen kann und warum, auch auf der Betreuungsseite | ✅ |
| Betreuungszugang für Babysitter, Großeltern oder Nachbarn (eingerichtet von erwachsenen Administratoren): höchstens 31 Tage, per Einladung oder QR-Code; zeigt nur die ausgewählten Kinder, ab Beginn der Betreuung ihre Termine im Zeitraum, ausgewählte Kontakte und Notrufnummern, Notfallinfos und Medikamente nur, wenn ausdrücklich angehakt; endet von selbst, früher beendbar oder verlängerbar, danach ist das Konto weg | ✅ |
| Ein bestehendes Konto über einen einmaligen, fünf Minuten gültigen QR-Code mit einem neuen Gerät koppeln | ✅ |
| Eigene Push-Benachrichtigungen ohne ntfy/Google (Android auch bei geschlossener App), Web Push für die Web-App, alternativ über ntfy; Mitteilungen je Art abschaltbar (Notfälle, „Bitte abholen“ und Hinweise zur Sicherheit von Konto und Familie immer an) | ✅ |
| Wandanzeige fürs Küchen-Tablet | ✅ |
| Texterkennung auf dem Gerät für Fotos, Scans und PDFs. Aus einem Schulbrief mit Frist können Termin und Aufgabe als getrennt prüfbare Entwürfe mit demselben Originalanhang entstehen. Termine unterstützen Fotos und Dateien. | ✅ |
| Kommentare an Terminen, Umfragen im Chat, Listen-Vorlagen (Packlisten) | ✅ |
| Mitteilung an die Beteiligten, wenn ein Termin verschoben, verlegt oder abgesagt wird oder jemand bringt bzw. abholt | ✅ |
| Vorrat mit Barcode-Scanner (Open Food Facts) und MHD-Erinnerung | ✅ (Scanner: Android, iOS, macOS) |
| Medikamentenplan mit Erinnerung und Vorrat | ✅ |
| Wochenvorschau (sonntags 18 Uhr) und auf Wunsch ein Tagesüberblick am Morgen (Termine, Fahrten, fällige Aufgaben, Abfall, Geburtstage, Essen, Wetter) als Mitteilung | ✅ |
| Widget für den Startbildschirm | ✅ Android (iOS: braucht bezahlten Apple-Entwickler-Account) |
| Was gerade läuft, auf dem Sperrbildschirm: Timer des Baby-Protokolls (Schlaf, Stillen, Spaziergang), Kochtimer, der eigene SOS-Alarm und „Bin unterwegs“ mit selbst weiterzählender Uhr; Namen nur, wenn auf dem Gerät „Namen auf dem Sperrbildschirm“ eingeschaltet ist (standardmäßig aus), mit „Inhalte anzeigen“ und ohne App-Sperre, sonst „Famio – Timer läuft“; ein Bereich, den die Server-Verwaltung ausblendet, verschwindet auch dort; je Gerät abschaltbar, ohne Push-Dienst von Apple oder Google (die App aktualisiert sie, solange sie läuft) | ✅ iOS 16.2+ (Live-Aktivitäten, Dynamic Island), Android (Live-Updates ab Android 16, sonst laufende Mitteilung) |
| Web-App im Browser und in der Home-Assistant-Seitenleiste (Add-on als Server oder nur als Client) | ✅ |
| „Teilen an Famio“: Text, Links, Fotos und Dateien aus anderen Apps in den Familien-Eingang, auf die Einkaufsliste (eine Zeile, ein Artikel), als Aufgabe, Notiz oder Dokument oder in den Familien-Chat; am Computer Dateien ins Fenster ziehen | ✅ Android, iOS, macOS, Windows, Linux |
| Multi-Device-Sync, offlinefähig, Rechte pro Datensatz | ✅ |
| Datenexport als ZIP (eigene Daten bzw. ganze Familie) | ✅ |
| Papierkorb für Aufgaben, Termine, Notizen und Dokumente mit 30 Tagen Aufbewahrung; Wiederherstellung auf allen Geräten nach aktueller Rechteprüfung | ✅ |
| Bestätigte Zuständigkeiten für Aufgaben und Bring-/Abholfahrten: Zusage, Absage, offene Rückmeldung und optionale Erinnerung; Terminserien je einzelne Fahrt | ✅ |

Exporte werden in den installierten Apps direkt in eine neue Datei geschrieben.
Am Computer wählt man dafür einen Zielordner; auf dem Telefon öffnet sich nach
dem Download die Teilen-/Speichern-Auswahl. Fortschritt und Abbruch sind im
Exportdialog verfügbar. Im Browser ist die ZIP-Datei auf 64 MiB begrenzt; für
größere Archive eine installierte App verwenden. Abgebrochene Downloads werden
aufgeräumt. Auf dem Telefon bleiben zum Teilen übergebene temporäre Archive
bis zum nächsten App-Start oder Abmelden erhalten.

Native Datei-Uploads beachten die vom Server übermittelte Größenbegrenzung
(bis 4 GiB). Größere Dateien werden beim Auswählen, Übertragen, verschlüsselten
Zwischenspeichern und Öffnen blockweise verarbeitet. Die Browserauswahl nennt
ihr zusätzliches Limit von 128 MiB vor der Auswahl. Dateivorschauen im Speicher
bleiben ebenfalls begrenzt; größere Bilder öffnen installierte Apps extern.

## Aufbau

```
packages/famio_shared   Datenmodelle + Sync-Protokoll (reines Dart, Server & App)
packages/famio_client   API-Client, lokale SQLite-DB, Sync-Engine (reines Dart)
server/                 Sync-Server (shelf, SQLite, WebSocket)
app/                    Flutter-App
homeassistant-addon/    Home-Assistant-Add-on (config.yaml, DOCS.md)
Dockerfile              Server-Image (standalone und Add-on)
```

### Sync

Alle Daten sind generische Datensätze (`SyncRecord`: Sammlung, ID, JSON-Daten,
Zeitstempel, Lösch-Markierung). Neue Module brauchen deshalb keine neuen
Server-Endpunkte, nur einen Eintrag in `Collections` und ein Modell.

1. Jede Änderung landet sofort in der lokalen SQLite-DB der App (offline nutzbar)
   und wird als „dirty“ markiert.
2. `POST /api/sync` schickt lokale Änderungen und holt alles seit der letzten
   bekannten Server-Revision – in einem Aufruf, seitenweise.
3. Konflikte: pro Datensatz gewinnt die spätere Änderung (last-writer-wins).
   Die App korrigiert ihre Uhr mit der Serverzeit; der Server kappt Zeitstempel
   aus der Zukunft. Jede Änderung nennt die Revision, auf der sie aufbaut: Hat
   ein anderes Mitglied den Datensatz inzwischen geändert (z. B. weil ein Handy
   offline war), hebt der Server die unterlegene Fassung in `conflicts` auf.
   Beide sehen auf der Startseite „Änderungen haben sich überschnitten“ und
   entscheiden – für Termine, Aufgaben, Notizen, Kontakte und Ähnliches, nicht
   für Haken und Lesemarken. Unentschiedenes verfällt nach 60 Tagen.
   Löschmarken hält der Server ein halbes Jahr; ein Gerät, das länger offline
   war, lädt danach einmal alles neu.
4. Über eine WebSocket-Verbindung (`/api/ws`) erfahren die anderen Geräte
   sofort von neuen Revisionen; zusätzlich wird jede Minute synchronisiert.

Kennt ein älterer Server eine Sammlung noch nicht, überspringt er sie und
meldet sie zurück; die App behält diese Änderungen lokal, bis der Server
aktualisiert ist. App und Server lassen sich so unabhängig aktualisieren.

Einkaufs-Artikel sind eigene Datensätze, damit zwei Personen gleichzeitig
verschiedene Artikel abhaken können, ohne sich zu überschreiben.

### Kalender und Erinnerungen

Aufgaben und Bring-/Abholfahrten können eine ausdrückliche Zusage verlangen.
Jede zugewiesene Person antwortet für sich; lokal gespeicherte Antworten sind
bis zum erfolgreichen Abgleich als noch nicht synchronisiert gekennzeichnet.
Wesentliche Änderungen an Inhalt, Zeit oder Zuständigkeit erfordern eine neue
Rückmeldung. Bei Terminserien gilt eine Zusage nur für die jeweilige Fahrt.
Optional erinnert der Server einmal pro Zuständigkeit und Inhalt an eine noch
offene Zusage. Die normale Ruhezeit und die Einstellungen zu Mitteilungsdetails
gelten auch dafür. Aufgaben benötigen für diese Erinnerung ein Fälligkeitsdatum;
es zählt das Tagesende in der Familienzeitzone. Abwesenheiten erzeugen keine
automatische Zusage einer Vertretung. Aufgaben, die nicht die ganze Familie
sieht, bekommt die Vertretung nur, wenn die abwesende Person das selbst erlaubt;
was nur sie sieht, nie. Trägt jemand anderes die Abwesenheit ein oder ändert sie,
bekommt sie eine Mitteilung.

Unter Einstellungen → Papierkorb lassen sich gelöschte Aufgaben, Termine,
Notizen und Dokumente während 30 Tagen wiederherstellen. Der Server bewahrt
die Löschstände samt vorhandenen Anhängen auf; sie belegen weiterhin Speicher.
Die Liste und die Wiederherstellung benötigen eine Serververbindung. Offline
erfolgte Löschungen erscheinen dort nach dem Abgleich. Auch ein vor seinem
ersten Upload gelöschter Eintrag wird nach Modell- und Dateirechteprüfung
aufbewahrt. Noch nicht übertragene Bearbeitungen vor dem Löschen bleiben
erhalten, solange der Server dieselbe Ausgangsrevision hat. Bei zwischenzeitlich
neuerem Serverstand ist dessen Inhalt maßgeblich. Rollenänderungen und
abgelaufene Vertretungsrechte gelten auch im
Papierkorb; eine Wiederherstellung überschreibt keinen inzwischen neu angelegten
Stand. Nach Ablauf werden die Löschstände bei der regelmäßigen Bereinigung
entfernt; nicht mehr benötigte Uploads kann die Dateibereinigung anschließend
freigeben. Konfliktkopien und Sicherungen haben ihre eigenen Aufbewahrungsfristen.

Serien werden nicht als Einzeltermine gespeichert, sondern als Regel
(`Recurrence`) plus Ausnahmen und erst beim Anzeigen in lokaler Zeit
aufgelöst – ein wöchentlicher Termin um 19:00 bleibt auch nach der
Zeitumstellung um 19:00. „Nur diesen Termin ändern“ trägt eine Ausnahme in die
Serie ein und legt einen Einzeltermin an.

Erinnerungen plant jedes Gerät selbst für die nächsten 14 Tage (Termine, an
denen man teilnimmt, und eigene bzw. nicht zugewiesene Aufgaben). Ein Termin
hat bis zu fünf Erinnerungen (`reminders`, Minuten vor dem Beginn, die
früheste zuerst); jede wird eine eigene Mitteilung. Ältere Apps kennen nur
eine Erinnerung (`reminderMinutes`): Famio schreibt dort die früheste mit. Ändert
oder löscht eine ältere App diese eine, gilt nur noch sie; sonst bleiben die
übrigen erhalten. Kalender-Apps bekommen über CalDAV eine VALARM je
Erinnerung, und ihre Alarme vor oder nach dem Beginn kommen zurück. Alarme,
die jemand in einer Kalender-App oder einem abonnierten Kalender stellt,
gelten wie in Famio gestellte für alle Teilnehmenden. Erinnerungen mehr als
366 Tage vor oder nach dem Beginn lässt Famio weg (auch der Server
speichert sie nicht); von mehr als fünf bleiben die fünf, die dem Beginn am
nächsten liegen.

| Plattform | Verhalten |
|---|---|
| Android, iOS, macOS, Windows | System-Benachrichtigung nach erteilter Berechtigung, auch bei geschlossener App |
| Linux | nur solange die App läuft (kein geplantes Anzeigen unter Linux) |

Nach der Berechtigung fragt Famio erst, wenn eine Erinnerung gesetzt wird. iOS
und macOS nehmen vorher keine Mitteilung an und melden das nicht. Famio
vergleicht deshalb nach dem Erlauben und bei jedem Start mit den Mitteilungen,
die das System wirklich geplant hat, und holt fehlende nach.

Eine Mitteilung antippen öffnet, worum es geht: die Aufgabe, den Termin an
seinem Tag, den Chat, das Kind, den Notfall, die Routine, die Packliste, den
Stundenplan mit dem Schulranzen für morgen oder die passende Seite (Fristen,
Abos, Verleih, Abfall, Vorrat, Medikamente). Das gilt für Erinnerungen, die eigenen Mitteilungen
des Servers, Browser-Mitteilungen und ntfy (dort über einen
`famio://open`-Link mit einer zufälligen Kennung; was sie öffnet, fragt die App
beim eigenen Server nach). Ist die App-Sperre an, öffnet Famio es nach dem
Entsperren; was es nicht mehr gibt, öffnet nur den Bereich. Auf dem
Sperrbildschirm entscheidet iOS: Ohne nutzbare Face ID oder Touch ID zeigt ein
Tipp nur kurz „Öffnen“, Wischen nach rechts öffnet Famio.

Liegen auf Android mehrere Mitteilungen in der Leiste, fasst Famio sie zu einem
Bündel zusammen. Ein Tipp auf das zugeklappte Bündel fragt in Famio, welche
gemeint ist; geht es bei allen um dasselbe (etwa Nachrichten aus einem Chat),
öffnet es sich gleich. Die geöffnete verschwindet aus der Leiste, die anderen
bleiben. Notfälle und ein klingelndes Handy stehen immer für sich.

Ob Erinnerungen auf einem Gerät ankommen, zeigt „Testerinnerung in
30 Sekunden“ unter Einstellungen → Push-Benachrichtigungen. Darunter stehen die
letzten fünf angetippten Mitteilungen, die Famio erreicht haben: Zeitpunkt, ob
Famio offen, im Hintergrund oder beendet war, und ob sie nur Famio öffnen,
nichts vom Inhalt. Fehlt dort ein Antippen, kam es nicht bei Famio an, etwa
weil iOS nur „Öffnen“ zeigte.

### Google Kalender, Apple Kalender & Co.

Der Abgleich läuft über ICS-Abo-Links, ohne Passwörter oder Google-Cloud-Projekt:

- **Famio → andere Kalender:** Jedes Mitglied erzeugt in der App
  (Kalender → ⇄) private Links unter `/ical/<token>.ics` – mit allen Terminen
  oder nur den eigenen. Serien werden als `RRULE` mit `TZID` exportiert.
  Apple Kalender lädt den Link vom Gerät aus, wenn das Abo lokal liegt (Mac:
  Ort „Auf meinem Mac“; iPhone: Einstellungen → Kalender) – das klappt im
  Heimnetz. **Google Kalender und iCloud-Abos laden von fremden Servern**,
  dafür muss Famio per HTTPS aus dem Internet erreichbar sein und
  `FAMIO_PUBLIC_URL` gesetzt werden (sonst: „Anfrage fehlgeschlagen“).
- **Andere Kalender → Famio:** ICS-Adressen (Google „Privatadresse im
  iCal-Format“, iCloud „Öffentlicher Kalender“, Schul-/Vereinskalender)
  werden als Abo gespeichert. Der Server ruft sie alle 30 Minuten ab (mit
  ETag), löst Serien inkl. `BYDAY`, `EXDATE` und verschobener Einzeltermine
  für −90 bis +400 Tage auf und verteilt sie als schreibgeschützte Datensätze
  (`external_events`) über den normalen Sync. Serien, die öfter als täglich
  wiederholen, und Regeln ohne möglichen Tag erscheinen nur einmal; das
  Auflösen läuft in einem eigenen Prozess mit Zeitgrenze, ein zu aufwendiger
  Kalender meldet am Abo einen Fehler.
- **Wer sieht verbundene Kalender?** Abos und CalDAV-/Google-Verbindungen
  gehören dem Mitglied, das sie angelegt hat; nur es kann sie ändern oder
  entfernen. Es teilt sie mit der ganzen Familie, ausgewählten Mitgliedern
  oder niemandem (`sharedWith`). Admins können im **Kalender-Profil** eines
  Mitglieds (Server-Verwaltung → Mitglied → Kalender) geteilte Kalender
  ausblenden (`GET/PUT /api/admin/users/<id>/calendars`). Der Server setzt
  daraus `visibleTo` der importierten Termine; ausgeblendete Termine gelangen
  nie auf die Geräte des Mitglieds. Abos von vor 0.12 gehören der Familie.
- **Kalender vom Handy → Famio (nur „Belegt“):** Für Kalender, die sich weder
  verbinden noch veröffentlichen lassen. Unter Kalender → ⇄ wählt man auf
  iPhone, iPad oder Android Kalender des Geräts aus. Die App liest sie dort
  (EventKit, `READ_CALENDAR`), fasst die belegten Zeiten der nächsten acht
  Wochen zusammen und überträgt nur diese als `busy_times`, einen Datensatz je
  Mitglied und Gerät. Abgesagte, abgelehnte und als „frei“ markierte Termine
  zählen nicht, ganztägige als Kalendertage. Der Server entfernt vor dem
  Speichern jedes unbekannte Feld; schreiben darf nur das Mitglied selbst,
  Gäste, Betreuungszugänge und Dienstkonten (auch Home Assistant und die
  Wandanzeige) erhalten nichts. Zu sehen sind die Zeiten nur im Kalender (eine
  Zeile je Person unter den Terminen des Tages) und bei „Wann haben alle
  Zeit?“. Gelesen wird beim Öffnen, höchstens alle 15 Minuten, und wenn sich
  im Kalender etwas ändert, solange Famio läuft. Ohne Lebenszeichen des Geräts
  zählen sie nach 14 Tagen nicht mehr, nach 30 löscht sie der Server. Ohne
  Server zeigt Famio die Termine selbst an, ohne sie zu speichern.

### CalDAV (Zwei-Wege)

- **Kalender-Apps → Famio (CalDAV-Server):** Unter `/dav/` (Discovery über
  `/.well-known/caldav`) sieht jedes Mitglied einen Kalender „Famio“ mit den
  Terminen, die es sehen darf. Apple Kalender (Mac, iPhone), Thunderbird und
  DAVx⁵ können Termine anlegen, ändern und löschen; unterstützt werden
  PROPFIND, `calendar-query`, `calendar-multiget` und `sync-collection`.
  Anmeldung mit Benutzername und einem **App-Passwort pro Gerät**
  (Einstellungen → Kalender verbinden); das Famio-Passwort funktioniert dort
  bewusst nicht. Vertrauliche Termine sieht eine Kalender-App nur, wenn es
  beim App-Passwort erlaubt wurde. Teilnehmer und Sichtbarkeit aus Famio
  bleiben beim Bearbeiten erhalten.
- **Erinnerungs-Apps → Famio:** Im selben Konto liegen die Aufgabenlisten
  „Famio-Aufgaben“ und je Einkaufsliste eine Liste (VTODO). Apple
  Erinnerungen (Mac, iPhone), Thunderbird und Tasks.org/jtx mit DAVx⁵
  können Einträge anlegen, abhaken, ändern und löschen; die Menge eines
  Einkaufsartikels steht in der Notiz. Einfache Wiederholungen (täglich,
  wöchentlich, monatlich, jährlich, auch „alle 2 Wochen“) übernimmt Famio;
  was es nicht kennt (Priorität, Wiederholung an bestimmten Wochentagen,
  Uhrzeit der Fälligkeit), bleibt erhalten und geht zurück an die App. Die
  Unterpunkte einer Aufgabe erscheinen dort als Unteraufgaben; neue
  Unteraufgaben, Abhaken, Einrücken und Ausrücken übernimmt Famio
  (Unteraufgaben haben in Famio nur Text und Haken). Neue Listen werden in Famio angelegt. Mit
  iCloud-Erinnerungen gleicht Famio nicht ab: Sie sind seit iOS 13 nicht
  mehr über CalDAV erreichbar.

### Bring! und Microsoft To Do

Unter Aufgaben bzw. Einkauf → „Mit anderen Apps verbinden“ verbindet jedes
Mitglied sein eigenes Konto und ordnet Famio-Listen Listen dort zu. Der
Server gleicht in beide Richtungen ab, alle 5 Minuten und kurz nach jeder
Änderung; haben beide Seiten denselben Eintrag geändert, gewinnt die
neuere Änderung, Löschungen gehen in beide Richtungen.

- **Bring!** (nur Einkaufslisten): Anmeldung mit E-Mail und Passwort; Famio
  behält nur das Token. Bring! hat keine offizielle Schnittstelle, Famio
  nutzt die der Bring!-Apps (wie die Home-Assistant-Integration). Ändert
  Bring! sie, pausiert der Abgleich mit einer Fehlermeldung. Gleichnamige
  Artikel werden beim ersten Abgleich zusammengeführt, die Menge steht in
  der Spezifikation. Bring! führt jeden Artikel nur einmal: Wird in Famio
  etwas erneut eingetragen, das abgehakt noch auf der Liste steht, kommt
  der abgehakte Eintrag zurück; zeigen trotzdem mehrere Famio-Einträge auf
  denselben Artikel (etwa von älteren Apps), bleibt beim Abgleich einer.
  Famio legt in Bring! keine Listen an: Eine neue Famio-Liste gleicht erst
  ab, wenn sie unter „Mit anderen Apps verbinden“ einer Bring!-Liste
  zugeordnet ist.
- **Microsoft To Do** (Aufgaben und Einkaufslisten): einmalig im
  Microsoft-Entra-Portal eine App registrieren (Kontotyp „beliebiges
  Organisationsverzeichnis und persönliche Microsoft-Konten“,
  „Öffentliche Clientflows zulassen“), ihre Anwendungs-ID in Famio
  eintragen und sich mit dem angezeigten Code anmelden. Der Server braucht
  dafür keine öffentliche Adresse. Die Unterpunkte einer Aufgabe sind dort
  ihre „Schritte“, in beide Richtungen.
- Eine Familie kann die Anbindungen in der Server-Verwaltung → Bereiche
  ganz abschalten.

### Kontoauszug ins Haushaltsbuch

Finanzen → Symbol „Kontoauszug importieren“ liest einen Kontoauszug, den
das Online-Banking als Datei exportiert: **CAMT.052/.053/.054** (XML, bei
den meisten Banken unter „Umsätze exportieren“) oder **CSV** deutscher
Banken (Sparkasse, Volksbank, DKB, ING, comdirect, Postbank, N26 …; die
Spalten erkennt Famio an ihren Namen, auch in Windows-1252). Die Datei wird
nur auf dem Gerät gelesen, Famio verbindet sich nicht mit der Bank.
Vorgemerkte Umsätze bleiben draußen. Jede Buchung bekommt eine Kategorie:
die, die die Familie für denselben Empfänger zuletzt gewählt hat, sonst
nach Stichworten (REWE → Lebensmittel, Stadtwerke → Wohnen …). Was schon
importiert wurde (überlappende Auszüge) oder wohl schon von Hand
eingetragen ist (gleicher Betrag binnen drei Tagen, oder eine monatliche
Buchung in diesem Monat), ist nicht angehakt.

### Paperless-ngx

Ein Admin verbindet unter Server-Verwaltung → Einstellungen → Paperless-ngx
das Dokumentenarchiv der Familie: Adresse, das Token eines
Paperless-ngx-Benutzers (im Benutzermenü unter „Mein Profil“; am besten ein
eigener Benutzer, der nur lesen darf) und ein Tag (Standard „Familie“). Der
Server holt alle 30 Minuten die Dokumente mit diesem Tag ab; sie erscheinen
unter Dokumente schreibgeschützt mit dem Hinweis „Paperless-ngx“, die
Kategorie folgt dem Dokumenttyp. Optional nennt der Admin ein
benutzerdefiniertes Feld vom Typ Datum (z. B. „Ablaufdatum“); dessen Wert
wird zur Ablauf-Erinnerung. Ablage, Volltext und Änderungen bleiben in
Paperless-ngx; die Datei holt der Famio-Server erst, wenn ein Mitglied sie
öffnet, und nur für Mitglieder, die das Dokument sehen (Auswahl in der
Einstellung, sonst alle Erwachsenen). Das Token bleibt auf dem Famio-Server.
Wird ein Tag in Paperless-ngx entfernt, verschwindet das Dokument beim
nächsten Abgleich. Eine Verbindung zu PaperBuddy aus Version 2.0.26 und
früher übernimmt der Server beim Update.

### E-Mail-Eingang

Ein Admin richtet unter Server-Verwaltung → Einstellungen → E-Mail-Eingang
ein Postfach ein: Server (IMAP), Verschlüsselung und Port (TLS, meist 993,
oder STARTTLS, meist 143; ohne Verschlüsselung meldet sich Famio nicht an),
Benutzername, Passwort, Ordner (Standard `INBOX`) und auf Wunsch die Adresse,
die im Eingang steht. Am besten ein eigenes Postfach nur für Famio, etwa eine
zweite Adresse beim Mailanbieter, an das die Familie Briefe von Schule, Kita,
Praxis oder Verein weiterleitet oder das sie dort angibt. Dazu kommen die
freigegebenen Absender: je Adresse das Mitglied (Erwachsene oder Kinder), in
dessen Namen die Mail im Eingang erscheint. Adressen mit Umlauten in der
Domain speichert Famio in ihrer ASCII-Form (`xn--…`), wie Mailserver sie
schreiben; Groß- und Kleinschreibung und zerlegte Umlaute zählen dabei gleich.
Domains mit Ersatzzeichen wie dem Kelvin-Zeichen, Vollbreitenbuchstaben oder
Akzenten, die Famio nicht mit ihrem Buchstaben verbinden kann, nimmt Famio
nicht an. Nötig ist außerdem der **prüfende Mailserver** des Anbieters, so wie
er in den Mails unter `Authentication-Results` steht (etwa `mx.example.org`);
ohne ihn legt Famio keine Mail ab. Die Einstellung schlägt ihn zum Übernehmen
vor, sobald er oben in mindestens drei der letzten Mails freigegebener
Absender steht und deren Absender bestätigt; diese Mails warten bis dahin und
kommen danach in den Eingang.

Der Server prüft das Postfach alle fünf Minuten und gleich nach dem Speichern
(„Jetzt prüfen“ in der Einstellung):

- Eine neue, ungelesene Mail eines freigegebenen Absenders wird ein Eintrag im
  Familien-Eingang: Betreff als Titel, der Text (aus reinen HTML-Mails lesbar
  gemacht) mit Absender und Datum, Anhänge als Dateien (höchstens 20 je Mail,
  jeder bis zur Upload-Grenze). Kleine Bilder im Text wie Logos einer Signatur
  fallen weg; was nicht übernommen wurde, steht im Eintrag. Kinderkonten
  sehen ihn nur, wenn die Mail von ihrer eigenen Adresse kam.
- Danach markiert der Server die Mail als gelesen. Sie bleibt im Postfach;
  Famio löscht und verschiebt nichts. Jede Mail kommt nur einmal in den
  Eingang, auch wenn sie später wieder ungelesen ist oder der Mailserver den
  Ordner neu nummeriert (dann zählen Message-ID, Absender, Datum und Betreff
  zusammen).
- Mails anderer Absender bleiben ungelesen und unberührt; die Einstellung
  zählt sie nur. Ebenso Mails, deren Absender der empfangende Mailserver
  geprüft hat, ohne dass die Prüfung bestanden ist: DMARC fehlgeschlagen, oder
  weder DMARC noch SPF (Absender des Umschlags) noch DKIM (signierende Domain)
  für die Domain des Absenders bestanden. Ein Ergebnis ohne die geprüfte
  Domain zählt nicht. Es zählt nur die oberste Kopfzeile
  `Authentication-Results` des eingetragenen prüfenden Mailservers (darunter
  kann eine vom Absender stammen, auch unter demselben Namen); fehlt sie, gilt
  der Absender als nicht bestätigt. Ein Semikolon in einer Absenderadresse in
  Anführungszeichen beginnt kein eigenes Ergebnis. Ein From-Feld mit mehreren Adressen, einer
  Gruppe oder zwei From-Feldern gilt nie als freigegebener Absender; die
  Einstellung zählt solche Mails als „Absender nicht lesbar“. Ein Komma im
  Namen vor der einen Adresse („Müller, Hans <…>“) geht.
- Beim ersten Abruf zählen nur ungelesene Mails ab einer Woche vor dem
  Einrichten. Mails freigegebener Absender sucht der Server zuerst, danach
  nur oberhalb der zuletzt angesehenen Mail; ungelesene Mails anderer
  Absender halten so nichts auf. Je Durchgang holt er höchstens 50 Mails ganz
  und sieht 1000 Kopfzeilen an, der Rest folgt beim nächsten. Mails über 25 MB
  holt der Server nicht ab, sie erscheinen mit einem Hinweis, ebenso eine
  Mail, deren Abruf dreimal abbrach oder die sich nicht in 30 Sekunden lesen
  ließ; solche Mails bleiben im Postfach ungelesen. Die übrigen Mails holt der
  Server unterdessen weiter ab. Wird eine Mail, die auf einen weiteren Versuch
  wartet, inzwischen im Mailprogramm gelesen, kommt sie nicht mehr in den
  Eingang. Nach dem Speichern der Einstellung versucht Famio Mails, die sich
  nicht ablegen ließen, noch einmal.

Die Absenderadresse einer Mail lässt sich fälschen. Famio verlässt sich auf die
Prüfung des empfangenden Mailservers und legt ohne eingetragenen prüfenden
Mailserver keine Mail ab. Das Passwort des Postfachs liegt in der verschlüsselten
Datenbank des Famio-Servers und geht an keine App; wer Server, Port,
Verschlüsselung oder Benutzernamen ändert, gibt es erneut ein. Schlägt der
Abruf fehl (Anmeldung, Zertifikat, nicht erreichbar), zeigt die Einstellung
den Grund und das Server-Log (nicht das Audit-Log) eine Zeile; der Server
versucht es nach 5, nach 30 und dann alle 60 Minuten wieder. Lehnt der
Mailserver Benutzername oder Passwort dreimal nacheinander ab (eine Absage
nur für den Moment zählt nicht), versucht Famio es erst nach dem Speichern
der Einstellung oder „Jetzt prüfen“ wieder, damit der Anbieter das Konto nicht
sperrt; die Admins bekommen dazu einmal eine Mitteilung. Das Zertifikat des Mailservers muss gültig sein; ein
Mailserver im Heimnetz geht, wenn sein Zertifikat vertrauenswürdig ist.

### PhotoVault

Ein Admin verbindet unter Server-Verwaltung → Einstellungen → PhotoVault die
Fotobibliothek der Familie: Adresse, PhotoVault-Konto und Passwort, bei
Zwei-Faktor-Anmeldung dazu der Code. Gemeint ist das Konto, dem die Fotos und
der Stammbaum gehören: In PhotoVault hat jedes Konto seine eigene Bibliothek,
ein eigens für Famio angelegtes Konto ist leer (die Einstellung weist dann
darauf hin). Famio erscheint in PhotoVault als Gerät
„Famio“ (dort jederzeit abmeldbar) und behält nur dessen Zugang, nicht das
Passwort. Alle 15 Minuten gleicht der Server ab:

- **Erinnerungen:** Was PhotoVaults Rückblick für den heutigen Tag früherer
  Jahre zeigt, erscheint auf der Startseite in der Kachel „Heute vor einem
  Jahr“. Die Kachel erscheint nur an Tagen, für die es etwas gibt, und lässt
  sich für den Tag ausblenden.
- **Wandanzeige:** In der Diashow der Wandanzeige laufen entweder die Fotos
  eines gewählten Albums (die neuesten 300) oder zufällige Fotos aus dem
  ganzen Zeitstrahl: alle drei Stunden 100 neue, ohne Videos, gesperrte
  Fotos und Papierkorb. PhotoVault kennt keine zufällige Reihenfolge; Famio
  fragt deshalb nach der Zahl der Fotos und holt dann einzeln das Foto an
  zufälligen Stellen des Zeitstrahls.
- **Chat-Fotos:** Neue Fotos aus dem Familien-Chat (nie aus Direktnachrichten)
  gehen als Beiträge an einen PhotoVault-Link zum Teilen, bei dem „Beiträge
  erlauben“ eingeschaltet ist (mit oder ohne Passwort); in PhotoVault werden
  sie angenommen oder abgelehnt. Gesendet wird erst ab dem Eintragen des
  Links, jedes Foto einmal.
- **Geburtstage:** Lebende Verwandte aus dem Stammbaum mit Geburtsdatum
  kommen zu den Geburtstagen – aber nur, wenn der Geburtstag noch nirgends
  steht: nicht bei einem Mitglied, Kind oder Kontakt mit demselben Tag und
  Namen und nicht in einem Kalender (eigene oder verbundene) als Eintrag an
  diesem Tag, der den Namen nennt oder „Geburtstag“ heißt. Was deshalb
  ausgelassen wird, zeigt die Einstellung mit Grund.

Bilder bleiben in PhotoVault; der Famio-Server holt eine Vorschau oder das
Bild erst, wenn ein Mitglied es ansieht, und nur für Mitglieder, die es sehen
dürfen (Auswahl in der Einstellung, sonst alle außer Gästen). Beim Trennen
meldet sich Famio in PhotoVault ab und entfernt Fotos und Geburtstage von
dort; in PhotoVault ändert sich nichts. Läuft PhotoVault im Heimnetz mit
eigenem Zertifikat, die Adresse mit `http://` eintragen oder ein gültiges
Zertifikat verwenden.

### PreppSuite

Was im Vorrat von PreppSuite unter der Mindestmenge liegt, exportiert
PreppSuite als Datei (Vorräte → Einkaufsliste → als Datei; auf dem Handy
über „Teilen“ → „In Dateien sichern“). In Famio öffnet eine Einkaufsliste
über ⋮ → „Fehlbestände aus PreppSuite …“ die Datei: Die Artikel stehen mit
der fehlenden Menge zur Auswahl, was schon offen auf der Liste steht, ist
nicht angehakt, und jeder Artikel bekommt einen Gang. Das Haushaltsziel
(Wasser und Kalorien für die eingestellten Tage) steht als Hinweis dabei,
nicht als eigene Zeile, damit dasselbe Wasser nicht doppelt gekauft wird.
  Für Mac, iPhone und iPad erstellt die App ein **Profil**
  („Apple-Gerät einrichten“) mit eigenem App-Passwort und der
  Zertifizierungsstelle des Servers: Apple Kalender sendet Passwörter nur
  über HTTPS und verlangt ein Zertifikat, das den Hostnamen nennt und
  höchstens 825 Tage gilt. Der Server erneuert sein Zertifikat deshalb
  selbst (gleicher Schlüssel) und nimmt die im Profil verwendete Adresse
  auf, sobald ein Erwachsener es erstellt (höchstens 20); weitere Namen
  über `FAMIO_TLS_NAMES`.
- **Famio ↔ iCloud, Nextcloud & Co. (CalDAV-Client):** Der Server gleicht
  alle 15 Minuten und nach jeder Änderung mit einem Kalender dort ab (ETag,
  CTag). Famio-Termine gehen hin (ohne vertrauliche), Termine von dort
  kommen in Famio an und sind dort bearbeitbar; haben beide Seiten geändert,
  gewinnt die neuere Änderung. Termine, die Famio nicht exakt abbilden kann
  (z. B. „jeden 2. Dienstag“, einzeln verschobene Serientermine), erscheinen
  schreibgeschützt, damit beim Zurückschreiben nichts verloren geht. Das
  Passwort (bei iCloud ein app-spezifisches) liegt nur verschlüsselt auf dem
  Server.
- **Google Kalender** spricht CalDAV nur mit OAuth. Dafür legt man einmalig
  in der Google Cloud Console ein eigenes Projekt mit OAuth-Client vom Typ
  „Desktop-App“ an (Google Calendar API und CalDAV API aktivieren,
  Veröffentlichungsstatus „In Produktion“). Die App meldet sich damit im
  Browser an (PKCE, Rücksprung auf `127.0.0.1`), der Server tauscht den Code
  gegen ein Refresh-Token und erneuert das Zugriffstoken selbst. Termine,
  die Google unter eigener Adresse ablegt, erkennt Famio an ihrer UID.

### Standort

Die Android-App teilt den Standort über einen Vordergrund-Dienst (sichtbare
Benachrichtigung), auch bei geschlossener App und nach einem Neustart; er
nutzt den stromsparenden Fused-Provider (bei ausgeschalteter
Netzwerk-Ortung GPS). Unter iOS übernimmt das Core Location im Hintergrund
(blaue Standortanzeige); nach dem Schließen startet iOS die App bei
größeren Ortswechseln selbst wieder – aber erst, wenn sie seit ihrer
Installation einmal lief. Wer Famio selbst über den Mac aufs iPhone spielt,
nimmt deshalb `app/tool/ios_install.sh <Runner.app> <Geräte-ID>…`: Es
installiert und startet Famio einmal (iPhone entsperrt). iPhones melden nur
bei Bewegung. Eine Position gilt nach 30 Minuten als möglicherweise
veraltet; meldet sich ein Handy einen Tag lang gar nicht, steht in „Wo ist
wer?“ „Handy meldet sich seit … nicht“, und nach zwei Tagen bekommen die
Erwachsenen einmal einen Hinweis. Beide
melden sich mit einem eigenen Token, das nur Positionen melden kann. Der Server hält die letzte Position pro Mitglied als
Datensatz (`member_locations`), erkennt Ankunft und Verlassen von Orten
(`places`, mit Toleranz gegen GPS-Sprünge; ankommen nur mit genauen
Positionen, verlassen auch mit ungenauen aus der Funkzelle, wenn sie
mindestens 1 km und die doppelte Ungenauigkeit entfernt liegen) und schreibt Hinweise
(`location_alerts`) für die Mitglieder, die sie abonniert haben. Positionen
werden nach **7 Tagen** gelöscht (Administratoren können 1 bis 365 Tage
wählen); den Verlauf sehen nur Eltern (Administratoren) und das Mitglied
selbst. Mitglieder ohne Handy (etwa kleine Kinder) blenden Erwachsene über
„…“ → „Hier ausblenden“ in „Wo ist wer?“ für die ganze Familie aus
(`location_settings`); unter „Ausgeblendet“ am Ende der Liste kommen sie
zurück. SOS-Alarm und Check-ins betrifft das nicht.

Pausieren und Beenden – auch Abmelden auf einem teilenden Handy oder seiner
Standort-Sitzung unter „Meine Geräte“ – geht nur mit dem **Eltern-Code**
(Einstellungen → Server-Verwaltung → Einstellungen). Ist keiner festgelegt
oder der Standort ausgeblendet, lässt sich ein Handy ohne Code abmelden.
Eltern, die ein Mitglied in der Server-Verwaltung abmelden, brauchen keinen
Code. Ein neues Passwort beendet das Teilen auf allen anderen Geräten; nur
das Handy, auf dem es geändert wird, teilt weiter. Endet die Famio-Sitzung
eines Handys anderswo (etwa unter „Meine Geräte“ am Laptop), teilt das Handy
weiter, und die Anmeldeseite bietet „Beenden“ an – wieder mit dem Eltern-Code.
Das Teilen endet auch, wenn ein Handy 90 Tage lang nichts gemeldet hat oder
das Mitglied zum Gast wird. Wie auch
immer ein Handy abgemeldet wird: Was es gemessen hat, ist danach nicht mehr
zu sehen, und ein anderes Handy des Mitglieds zählt sofort, ohne Hinweise
auf eine Ankunft oder ein Verlassen, die es nicht gab.
Technisch verhindern lässt sich das Abschalten auf einem Handy nicht (App
deinstallieren, Berechtigung entziehen); Famio zeigt den Eltern aber an,
wenn ein Handy keine Positionen mehr schickt, die Berechtigung fehlt oder
GPS aus ist. Kartenkacheln kommen von OpenStreetMap oder von einem eigenen
Kachelserver (Server-Verwaltung → Einstellungen → Kartenserver). Eine fertige
self-hosted Martin-Konfiguration für PMTiles/MBTiles liegt unter
[`deploy/maps/`](https://github.com/Dasevo-Digital/Famio/blob/main/deploy/maps/README.md).

**Ankunft erwarten** (`arrival_watches`, nur Erwachsene schreiben und
sehen es): Am Ort legt ein Erwachsener fest, wer an welchen Wochentagen
spätestens wann dort sein soll, ab wann ein Aufenthalt zählt (Standard 90
Minuten vorher), einen Puffer (Standard 15 Minuten) und ob nur an
Schultagen. Ist die Person bis Uhrzeit plus Puffer nicht dort gewesen,
bekommen die übrigen Erwachsenen einmal am Tag einen Hinweis („Lena ist noch
nicht bei „Schule“ angekommen (erwartet bis 08:00).“), Art „Orte und
Standort“. Famio rät dabei nicht: „noch nicht angekommen“ heißt es nur, wenn
eine genaue Position nach der Uhrzeit klar woanders liegt und nichts Neueres
nahe am Ort. Sonst nennt der Hinweis, warum es unklar ist: keine genaue
Position seit der Uhrzeit, eine zu ungenaue nahe am Ort, mehrere teilende
Geräte, Teilen pausiert oder aus. Kommt die Person danach an, erfahren es die
Erwachsenen, die nicht ohnehin Ankunfts-Hinweise für den Ort bekommen; wer
erst nach dem Puffer kam, als „Später angekommen“. Eine Prüfung, die der
Server verpasst hat, holt er bis zu zwei Stunden nach, nach einem Neustart
aber erst nach 15 Minuten, damit die Handys nachreichen können, was sie
inzwischen gemessen haben. Nie an Feiertagen des Bundeslands bzw. Kantons
(ohne Auswahl: an denen aller), im Familienurlaub, bei einer Abwesenheit der
Person, wenn ihr Standort-Zeitplan das Teilen von „Ab“ bis zur Uhrzeit nicht
ganz abdeckt (eine Ankunft in der Lücke könnte Famio nicht sehen), oder bei
ausgeblendetem Standort; mit „Nur an Schultagen“ auch nicht in den
Schulferien (Deutschland: KMK-Termine des Bundeslands und abonnierte
Schulferien-Kalender; Österreich: nach Schulzeitgesetz). Für Tage, deren
Schulferien Famio nicht kennt (nach dem Ende der KMK-Tabelle ohne
abonnierten Kalender, ohne Bundesland, in der Schweiz), sagt der Hinweis
dazu, dass Famio nicht weiß, ob Schule ist; der Dialog zeigt, bis wann die
Schulferien bekannt sind. Die KMK-Tabelle (`officialSchoolHolidays`) muss
deshalb jedes Jahr ergänzt werden. Die Ankunft eines Erwachsenen erwarten nur
er selbst oder ein Admin, denn sie wertet aus, wo er war; er bekommt dazu
einmal eine Mitteilung, die sich nicht abschalten lässt. Einen Ort, an dem
jemand erwartet wird, benennen Kinder um, verschieben, vergrößern oder
löschen ihn aber nicht. Ausgewertet werden nur die ohnehin geteilten
Positionen; zusätzlich merkt sich der Server je Erwartung und Tag nur, ob er
Bescheid gesagt oder den Tag ohne Hinweis geprüft hat (`arrival_notices`,
ohne Position, zwei Tage; auch „Alle Daten löschen“ lässt sie stehen, damit
niemand denselben Hinweis zweimal bekommt).

In der Server-Verwaltung ist der Anbieter familienweit auswählbar:
**OpenStreetMap**, **eigener Martin-Server** oder **eigene XYZ-Adresse**.
Martin und eigene Adressen müssen HTTPS und die Platzhalter `{z}`, `{x}` und
`{y}` verwenden. Bestehende Kacheladressen bleiben als „Eigene XYZ-Adresse“
erhalten; die Auswahl wird beim nächsten Abgleich an alle Apps verteilt.

### Rollen

Neben der Admin-Rolle hat jedes Mitglied eine Rolle, die der Server bei
jedem Sync durchsetzt:

- **Erwachsen:** alles, was für das Mitglied sichtbar ist.
- **Kind:** darf Ämter, Belohnungen, Routinen und Taschengeld nicht
  verwalten; erledigte Ämter und Belohnungswünsche sind Anfragen, die ein
  Erwachsener bestätigt. Eine abgelehnte eigene Anfrage stellt es erneut oder
  nimmt sie zurück; Routinen hakt es nur für sich selbst ab. Gesundheitsdaten erhält es nur, wenn es dafür
  ausgewählt ist; es darf dann eintragen und abhaken, aber weder Medikationspläne
  und Kinderprofile ändern noch festlegen, wer etwas sieht. Aus dem
  Familien-Eingang sieht es nur, was beim Ablegen „Auch für Kinder sichtbar“
  bekam, und was es selbst abgelegt hat. Sein Konto löscht es nicht selbst;
  das macht ein Erwachsener in der Server-Verwaltung.
- **Gast:** bekommt nur Kalender, Termin-Kommentare, Chat, Einkauf,
  Aufgaben, Essen, Kontakte, Ämter und Vorrat; schreiben darf er nur Chat,
  Einkaufsartikel, Aufgaben, Kommentare und Umfrage-Stimmen. Von den
  Aufgaben sieht er nur die, die ihm zugewiesen oder unter „Wer darf es
  sehen?“ für ihn freigegeben sind. Standort und Kalender-Verbindungen sind
  für Gäste gesperrt. Von fremden Aufgaben zählt nur, was er selbst abhakt,
  gemessen an dem Stand, auf dem seine Änderung beruht: Was die Familie
  inzwischen abgehakt oder zurückgenommen hat, bleibt. Eine wiederkehrende
  Aufgabe rückt nur beim Abhaken weiter.
- **Dienstkonto** (Home Assistant, Wandanzeige): sieht, was Erwachsene sehen,
  aber nie Gesundheitsdaten und Notfallangaben; vertrauliche Termine nur als
  belegte Zeit. Mit „Abhaken und Einkauf“ zählt bei Aufgaben wie bei Gästen
  nur das Abhaken; anderen Programmen als der Famio-App meldet der Server
  (`partly_kept`), wenn er mehr verworfen hat.

Zusätzlich kann ein Administrator jedem Mitglied eine **Beziehung** geben,
etwa „Oma“, „Onkel“ oder „Patentante“. Famio zeigt sie vor dem Namen
(„Oma Ute“) in Auswahllisten, im Chat, beim Bringen und Abholen und in
Mitteilungen. Sie ist nur eine Bezeichnung: Was jemand sehen und ändern darf,
folgt weiter der Rolle.

Vertrauliche Termine erreichen Gäste und Kinder nur, wenn sie beteiligt sind.
Widget, Wandanzeige und Erinnerungen nennen sie nur als „Belegt“ bzw. „Termin“.

### Push-Benachrichtigungen

**Direkt über Famio (ohne ntfy, ohne Google):** Der Server legt jede
Benachrichtigung drei Tage lang für die betroffenen Mitglieder ab
(`notices`-Tabelle in der verschlüsselten Datenbank). Geräte holen sie mit
`GET /api/notifications?after=<id>&wait=<s>`; der Server hält die Anfrage
offen (höchstens 300 s), bis etwas Neues kommt (Long-Polling).

- Android: Ein Vordergrund-Dienst (`NotifyService`, Typ `remoteMessaging`)
  holt sie mit einem eigenen Token, das nur Benachrichtigungen lesen kann
  (`POST /api/notifications/device-token`) – auch bei geschlossener App und
  nach einem Neustart. Der Sperrbildschirm zeigt nur den kurzen Hinweis.
- macOS, Windows, Linux: Die laufende App fragt ebenso ab und zeigt Neues,
  wenn sie nicht im Vordergrund ist (standardmäßig an).
- iPhone: Ohne Apples Push-Dienst (kostenpflichtiges Entwicklerkonto) nur bei
  offener App – dort bleibt ntfy der Weg.

Pro Gerät lässt sich einstellen, ob Namen und Texte angezeigt werden.

**Welche Mitteilungen?** Unter Einstellungen → Push-Benachrichtigungen schaltet
jedes Mitglied Arten ab, für alle seine Geräte, Browser und ntfy zugleich
(`GET`/`PUT /api/me/notice-kinds`, `{"off": ["chat", …]}`; unbekannte Arten
lässt der Server weg). Was abgeschaltet ist, schickt der Server auf keinem Weg
und legt es auch nicht für die Geräte ab; in Famio selbst steht alles wie
gewohnt. Eine eigene Liste der Mitteilungen in der App gibt es nicht.

| Art (`off`) | Mitteilungen |
|---|---|
| Chat-Nachrichten (`chat`) | neue Nachrichten in Familie und Direktchats |
| Aufgaben (`tasks`) | neu zugewiesene Aufgaben, Zusagen und offene Zusagen zu Aufgaben |
| Termine (`events`) | neue, geänderte und abgesagte Termine für einen, eigene Fahrten (bringen, abholen), Kommentare, Zusagen und offene Zusagen zu Fahrten |
| Ämter und Punkte (`chores`) | Anfragen, Bestätigungen und Ablehnungen |
| Orte und Standort (`places`) | Ankunft und Abfahrt an Orten, „Bin unterwegs“ |
| Sicherheit (`safety`) | Check-ins, eine erwartete Ankunft fehlt (und die Ankunft danach), ein Handy meldet sich nicht, Akku fast leer |
| Einkauf (`shopping`) | offene Einkäufe beim Ankommen im Laden |
| Familie und Famio (`family`) | Ende eines Betreuungszugangs, Änderungen an der eigenen Abwesenheit, neue Version, ablaufende Installation |

**Geänderte Termine:** Wer an einem Termin teilnimmt oder bringt bzw. abholt,
erfährt, wenn ein anderer ihn verschiebt, verlegt oder absagt oder die Fahrt
ändert, mit altem und neuem Wert („15:00 → 14:00“, das Datum nur, wenn es sich
ändert). Wer neu dazukommt, bekommt ihn als neuen Termin, wer bringt oder
abholt, als „Du bringst: …“. Ein Termin für die ganze Familie (niemand
ausgewählt) meldet sich nur bei denen, die fahren. „Nur diesen Termin“ einer
Serie ist eine Mitteilung, eine Änderung der ganzen Serie auch. Der Server
wartet, bis zwei Minuten lang nichts mehr geändert wurde (höchstens fünf), und
fasst zusammen: Zweimal verschoben ist eine Mitteilung, gelöscht und rückgängig
gemacht keine. Nichts meldet er bei Notizen, Titel, Farben, Erinnerungen,
Anhängen und Sichtbarkeit, bei vergangenen und abonnierten Terminen und an die
Person, die geändert hat. Vertrauliche Termine nennt die Mitteilung nicht: weder
Titel noch Ort noch Zeit.

„Sicherheit“ ist eine eigene Art: Wer Ankunft und Abfahrt abschaltet, erfährt
weiter, wenn eine erwartete Ankunft fehlt; sie lässt sich einzeln abschalten.

Immer an und nicht abschaltbar: SOS-Alarm und „Notfall beendet“, Klingeln, die
Bitte um einen Check-in, der Check-in „Bitte abholen“ (in jeder Sprache), eine
neue Anmeldung, der Export aller Daten, ein neues Mitglied über Home
Assistant, der Hinweis „Ankunft wird erwartet“ an den, auf dessen Ankunft
gewartet wird, und „E-Mail-Eingang angehalten“.
Erinnerungen, die man selbst stellt (Termine, Aufgaben, Medikamente,
Tagesüberblick), plant das Gerät selbst; die Schalter gelten für sie nicht.
Chat- und Ortsmeldungen, die eine App ohne eigene Push-Verbindung selbst
anzeigt, folgen ihnen dagegen, ebenso die Ortsmeldungen eines Handys, das den
Standort teilt. Dafür hält jedes Gerät die Wahl je Konto und Server vor,
fragt sie beim Zurückkehren in die App neu ab und löscht sie beim Abmelden.
Ältere Apps zeigen die Schalter nicht, der Server wendet sie trotzdem an.

**Web-App (Web Push):** Unter Einstellungen → Push-Benachrichtigungen lässt
sich der Browser anmelden. Dann kommen Mitteilungen auch, wenn kein Tab offen
ist. Der Browser gibt dafür eine Adresse bei seinem Push-Dienst heraus
(Google, Mozilla, Apple oder Microsoft). Der Server verschlüsselt jede
Nachricht für genau diesen Browser (RFC 8291) und signiert sie mit seinem
VAPID-Schlüssel (RFC 8292). Der Schlüssel entsteht beim ersten Gebrauch und
liegt in der Datenbank. Der Push-Dienst sieht also nur Chiffretext, und es
braucht kein Konto bei ihm.

- Ziele sind nur die Push-Dienste der Browser. Andere Adressen lehnt der
  Server ab.
- Ein Abo, das der Dienst nicht mehr kennt (404/410), löscht der Server.
- Der Service Worker `famio_push.js` zeigt nur Mitteilungen an. Er speichert
  nichts zwischen, die Web-App kommt also weiter immer frisch vom Server.
- Auf iPhone und iPad geht das nur, wenn Famio über „Zum Home-Bildschirm“
  geöffnet wird.
- Im Home-Assistant-Panel gibt es keine Browser-Mitteilungen.
- Beim Abmelden endet das Abo.

API: `GET /api/me/web-push` (Schlüssel und Browser),
`POST /api/me/web-push` (`endpoint`, `keys.p256dh`, `keys.auth`, `device`,
optional `test`), `POST /api/me/web-push/unsubscribe`,
`DELETE /api/me/web-push/<id>`, `POST /api/me/web-push/<id>/test`.

**Alternativ über ntfy:** Jedes Mitglied kann in den Einstellungen Geräte mit einem ntfy-Thema
eintragen (`https://ntfy.sh/<geheimer-name>` oder ein eigener ntfy-Server,
optional mit Token). Öffentliche Ziele müssen HTTPS verwenden; ein privater
oder HTTP-ntfy-Server braucht die ausdrückliche Serverfreigabe
`FAMIO_ALLOW_PRIVATE_PUSH_HOSTS=true`. Der Server meldet dort neue Nachrichten, zugewiesene
Aufgaben, neue, geänderte und abgesagte Termine, Termin-Kommentare,
Ämter-Anfragen und Ortsmeldungen (außer den abgeschalteten Arten). Ohne
„Details“ enthält die Meldung nur einen Hinweis wie „Neue Nachricht“ –
Namen und Inhalte verlassen den Server dann nicht.

### Sichtbarkeit und Dateien

Datensätze können ein Feld `visibleTo` (Mitglieds-IDs) tragen. Der Server
liefert sie nur an diese Mitglieder aus, lehnt Schreibzugriffe anderer
stillschweigend ab und schickt Mitgliedern, denen die Sicht entzogen wird,
eine Löschmarke. Einzelchats und private Dokumente nutzen das. Was dazu je
Rolle gilt, steht an einer Stelle (`RecordVisibility` in `famio_shared`): Der
Server liefert danach aus, und die Apps zeigen damit schon vor dem Speichern,
wer einen Eintrag sehen wird. Dateien
(`POST /api/files`) darf laden, wer sie hochgeladen hat oder einen sichtbaren
Datensatz sieht, der sie referenziert – so schützt die Sichtbarkeit eines
Dokuments auch seine Datei. Vorschaubilder erzeugt der Server; unbenutzte
Uploads werden nach 24 Stunden gelöscht.

### Anmeldung

Eigene Konten mit Passwort (PBKDF2) und Session-Token. Beim ersten Start legt
die App das Admin-Konto an. Im Home-Assistant-Add-on werden HA-Benutzer, die
Famio über die Seitenleiste (Ingress) öffnen, automatisch angelegt und können
dort ein Passwort für die App setzen. Der erste wird Administrator, alle
weiteren kommen als Gast dazu, bis ein Administrator ihre Rolle festlegt
(die Administratoren bekommen dazu eine Mitteilung). Die Ingress-Header werden nur von der
Supervisor-Adresse `172.30.32.2` akzeptiert.

Ein neues Passwort braucht mindestens 8 Zeichen und darf nicht leicht zu
erraten sein: Der Server lehnt häufige Passwörter und Wörter ab (auch mit
Ziffern oder Zeichen davor und dahinter oder als „P@ssw0rt“), dazu
Tastaturreihen, Zahlenfolgen, reine Zahlen unter 12 Stellen und die Namen der
Familienmitglieder mit wenigen Zeichen drumherum. Die Prüfung läuft auf dem
Server, ohne Online-Abfrage. Bestehende Passwörter bleiben gültig.

**Zwei-Faktor-Anmeldung (TOTP):** Unter Einstellungen → Anmeldung & Sicherheit
richtet jedes Mitglied eine Authenticator-App ein (QR-Code, RFC 6238, 30 s,
6 Stellen) und bekommt 10 Wiederherstellungscodes, die je einmal gelten. Ein
Code gilt nur einmal (auch nicht innerhalb seiner 30 Sekunden erneut),
Fehlversuche werden wie Passwörter gedrosselt. Ausschalten braucht Passwort und
Code. In der Server-Verwaltung lässt sich die Zwei-Faktor-Anmeldung **für
Administratoren, alle Erwachsenen (ohne Kinder und Gäste) oder alle**
verlangen: Betroffene sehen dann nur die Einrichtung bzw. eine Code-Abfrage,
bis sie erledigt ist. Administratoren können
sie für ein Mitglied zurücksetzen (Handy verloren). CalDAV-App-Passwörter und
die Standort-Tokens der Handys sind davon nicht betroffen. Die
Home-Assistant-Integration fragt den Code bei der Einrichtung einmal ab und
bleibt dann angemeldet.

**Single Sign-On (OpenID Connect):** Server-Verwaltung → Einstellungen →
Single Sign-On: Anbieter-Adresse (Issuer), Client-ID und -Secret eintragen,
beim Anbieter die angezeigte Weiterleitungs-Adresse
(`https://<öffentliche Adresse>/api/auth/sso/callback`) registrieren. Geht mit
Authentik, Keycloak, Authelia, Zitadel, Google, Microsoft Entra u. a.; braucht
die öffentliche Adresse. Mitglieder verknüpfen ihr Konto einmal unter
Anmeldung & Sicherheit (oder, wenn eingeschaltet, über gleiche Benutzernamen)
und melden sich dann mit „Mit … anmelden“ an: Die App öffnet den Browser,
zeigt einen sechsstelligen Code und wartet, bis die Anmeldung dort fertig ist –
ohne App-Links, auf allen Plattformen. Nach dem Anbieter nennt Famio im Browser
das anfragende Gerät und fragt diesen Code ab; erst dann gilt die Anmeldung
(bzw. Verknüpfung). Wer einen fremden Anmeldelink zugeschickt bekommt, kennt den
Code nicht. Bestätigen kann nur der Browser, der vom Anbieter zurückkam (ein
kurzlebiges Cookie nur für diese Seite). Nach fünf falschen Codes endet der
Vorgang, offene Anmeldungen sind je Adresse begrenzt. Famio ist vertraulicher Client (Code-Austausch mit Secret und
PKCE, `state`, `nonce`; Aussteller, Empfänger und Ablauf des ID-Tokens werden
geprüft). Eine SSO-Anmeldung erfüllt auch die Zwei-Faktor-Pflicht – die
übernimmt dann der Anbieter.

**Passkeys (WebAuthn):** In der Web-App lassen sich unter Anmeldung &
Sicherheit Passkeys anlegen. Danach meldet man sich mit Fingerabdruck,
Gesicht oder PIN an statt mit dem Passwort („Mit Passkey anmelden“).

- Der private Schlüssel bleibt auf dem Gerät oder im Passwort-Manager. Der
  Server speichert nur den öffentlichen Schlüssel (ES256 oder RS256) und
  prüft die Signatur über eine Challenge, die nur einmal gilt.
- Die Gerätesperre ist Pflicht („user verification“). Darum erfüllt ein
  Passkey auch die Zwei-Faktor-Pflicht.
- Ein Passkey gehört zu der Adresse, unter der er angelegt wurde
  (Relying-Party-ID ist der Hostname der Web-App). Eine nachgemachte Seite
  kann ihn nicht benutzen.
- Das Anlegen verlangt das Passwort. Mit einer gestohlenen Sitzung lässt sich
  also kein eigener Schlüssel hinterlegen.
- Passkeys gehen nur über HTTPS mit einem Domainnamen (oder auf `localhost`),
  nicht mit einer IP-Adresse und nicht im Home-Assistant-Panel.
- Die installierten Apps zeigen die Passkeys an und können sie entfernen, aber
  nicht anlegen.

API: `POST /api/auth/passkey/options`, `POST /api/auth/passkey`,
`GET /api/me/passkeys`, `POST /api/me/passkeys/options` (mit `password`),
`POST /api/me/passkeys`, `DELETE /api/me/passkeys/<id>`.

### Sicherheit und Datenschutz

Famio speichert auch Gesundheitsdaten (Vorsorge, Impfungen, Wachstum,
Dokumente). Umgesetzt ist:

Die folgende technische Übersicht ergänzt die ausführlichen
[Datenschutzinformationen](https://github.com/Dasevo-Digital/Famio/blob/main/docs/datenschutz.md), ersetzt sie aber nicht.

| Bereich | Schutz |
|---|---|
| Transport | HTTPS ist auch im Heimnetz Standard (Port 8766 mit eigener Zertifizierungsstelle); die App vertraut nach Bestätigung des Fingerabdrucks dem Schlüssel des Servers (Server mit öffentlichem Zertifikat prüft sie wie jeder Browser); Klartext-API aus dem Netz ist standardmäßig gesperrt (`FAMIO_REQUIRE_TLS`); HSTS hinter dem Proxy; Token nur im `Authorization`-Header |
| Anmeldung | PBKDF2-SHA256 mit 600 000 Runden (im eigenen Isolate), Drosselung bei Fehlversuchen (pro Adresse, pro Konto; ein Konto, das sich von einer Adresse schon angemeldet hat, sperrt dort niemand sonst aus; veraltete Kalender-Passwörter zählen nicht), Einrichtungscode für den ersten Admin auch im Heimnetz; optional Zwei-Faktor (TOTP, auf Wunsch Pflicht), Passkeys (WebAuthn) und Single Sign-On per OpenID Connect |
| Sitzungen | Nur gehasht gespeichert, Ablauf nach 90 Tagen Inaktivität, Geräte einzeln abmeldbar, Passwortänderung meldet andere Geräte ab; der Mitteilungsdienst eines Android-Handys endet immer mit der Anmeldung der App dort; ein neues Gerät kann einmalig per fünf Minuten gültigem QR-Code gekoppelt werden; meldet sich jemand mit einem schon angemeldeten Konto auf einem weiteren Gerät an, bekommen die anderen Geräte eine Mitteilung; „Das war ich nicht“ unter „Meine Geräte“ meldet das fremde Gerät ab und führt zum Passwortwechsel |
| Zugriff | Sichtbarkeit pro Datensatz serverseitig (`visibleTo`), gilt auch für Admins und Dateien (der Familien-Export der Server-Verwaltung ist eine vollständige Sicherung samt privater Einträge; die anderen Erwachsenen bekommen dabei eine Mitteilung); Kinderdaten (inkl. Protokoll, Notfalldaten, Schwangerschaft) nur für Sorgeberechtigte; Gesundheitsdaten gehen unabhängig von `visibleTo` nie an Dienstkonten und an Kinderkonten nur, wenn sie benannt sind (`Collections.health`, auch Dokumente der Kategorie Gesundheit); wird ein Konto gelöscht, geht alles mit, was nur diese Person sehen konnte (auch Dateien); Wetter nur nach Zustimmung mit gerundeten Koordinaten |
| Browser | Uploads nie als HTML/SVG ausgeliefert (`attachment`, CSP `sandbox`), CSRF-Schutz über `application/json`, `nosniff`, `no-store`; die Web-App darf außer dem eigenen Server nur Open-Meteo, Open Food Facts, GitHubs Release-Liste und den eingestellten Kartendienst ansprechen (CSP `connect-src`) und Bilder nur vom eigenen Server und vom Kartendienst laden (`img-src`), Rezeptseiten und ihre Fotos holt der Server (ohne private Ziele, auch nicht über Weiterleitungen) |
| Server | Datenbank und Dateien verschlüsselt (SQLite3MultipleCiphers, ChaCha20-Poly1305), Schlüssel getrennt von den Daten (`FAMIO_KEY_FILE`); nur für den Famio-Benutzer lesbar (umask 077), redigiertes Request-Log, Audit-Log, Größenlimits (Anfragen ohne Anmeldung 16 KB, sonst 64 KB; mehr nur für Abgleich, Kalenderdateien und Uploads) |
| Betrieb | Docker read-only ohne Capabilities; systemd-Sandbox (`systemd-analyze security`: 3.0 OK) |
| Geräte | Lokale Datenbank und Dateicache verschlüsselt, Schlüssel und Anmeldung im Schlüsselbund des Systems (Keychain, Android Keystore, Windows DPAPI, KWallet/GNOME); beim Abmelden gelöscht; Android ohne Cloud-Backup, Sperrbildschirm ohne Inhalt; optionale App-Sperre mit Fingerabdruck, Gesicht oder Geräte-PIN (sofort oder nach 1, 5 oder 15 Minuten im Hintergrund, Kamera, Dateiauswahl und Scanner frühestens nach einer Minute; unter Einstellungen → Dieses Gerät; nicht unter Windows, Linux und im Browser), dazu verdeckt in der App-Übersicht und unter Android ohne Bildschirmfotos; „Inhalte anzeigen“ aus lässt auch Erinnerungen nichts mehr verraten; Kopien für andere Apps werden nach einer Stunde entfernt, unter Linux liegen sie im eigenen Benutzerordner |
| Kalender vom Handy | Nur belegte Zeiten, zusammengefasst; Titel, Orte, Teilnehmer und Kalendernamen bleiben auf dem Gerät, und der Server verwirft alles andere; nicht für Gäste und Dienstkonten |
| Kalender-Abos | Termine lassen sich als *vertraulich* markieren (nie im Abo, nie bei iCloud & Co., in Mitteilungen ohne Titel); Abos auf Wunsch nur als „Belegt“ ohne Details |
| CalDAV | Eigenes App-Passwort pro Kalender-App (80 Bit, einzeln widerrufbar, Drosselung, nur mit dem Kontopasswort anzulegen, endet mit dem Passwortwechsel), Passwörter für iCloud & Co. nur verschlüsselt auf dem Server, geschickt werden sie nur an Adressen desselben Anbieters |
| Standort | Nur nach Einschalten auf dem eigenen Handy, dauerhaft sichtbare Benachrichtigung; Token des Handys kann nur Positionen melden; Verlauf 1–365 Tage, nur für Administratoren und die Person selbst; Pausieren nur mit Eltern-Code |

Bewusst offen bzw. Aufgabe des Betriebs:

- **Sicherung testen:** [`tool/famio-backup.sh`](https://github.com/Dasevo-Digital/Famio/blob/main/tool/famio-backup.sh)
  erzeugt mit `age` eine authentifizierte, verschlüsselte Sicherung aus
  Daten und getrenntem Schlüssel und entpackt sie nur in ein neues Ziel. Den
  Dienst dafür kurz stoppen; die vollständige Anleitung steht weiter unten.
  Ohne `famio.key` sind Datenbank und Dateien nicht lesbar – fehlt sie,
  startet der Server bewusst nicht, statt leer neu anzufangen.
- **Unverschlüsseltes HTTP** (Port 8765) dient nur Loopback, Healthcheck und
  vertrauenswürdigen HTTPS-Proxys. Die API lehnt Klartext aus dem Netz
  standardmäßig ab. Nur für eine befristete Migration alter Clients kann
  `FAMIO_REQUIRE_TLS=false` gesetzt werden.
- **Kalender-Feeds** sind geheime Links; wer den Link hat, sieht die
  Termine. Google/Apple speichern die abonnierten Termine – vertrauliche
  Termine sind nie enthalten.
- **Geöffnete Dokumente:** Zum Anzeigen in einer anderen App (PDF-Viewer)
  entsteht kurz eine unverschlüsselte Kopie im Temp-Ordner; sie wird nach
  spätestens einer Stunde beim nächsten Aufräumen gelöscht. Ebenso liegt der
  Bericht für den Arzt zum Teilen auf Telefonen kurz dort; erstellt wird er
  auf dem Gerät, nicht auf dem Server. Fotos und Dateien
  aus Kamera, Auswahl und Scanner legt das Betriebssystem ebenfalls kurz
  unverschlüsselt im Zwischenspeicher der App ab.
- **Kartenkacheln** lädt die App standardmäßig von OpenStreetMap; die
  OSM-Server sehen dabei IP-Adresse und Kartenausschnitt; weil die Karte
  den Positionen der Familie folgt, lässt sich daraus ungefähr ableiten, wo
  jemand ist. Mit eigenem Kachelserver bleibt auch das im Haus.
- **Administratoren** können Passwörter zurücksetzen und sich so Zugang
  verschaffen – das steht im Audit-Log (`docker logs famio | grep audit`).

### Server-Verwaltung

Administratoren verwalten den Server aus jeder angemeldeten App heraus
(Einstellungen → Server-Verwaltung, API unter `/api/admin/…`):

- **Einrichtung:** eine Checkliste (Status, und auf der Startseite
  „Einrichtung abschließen“, bis alles erledigt oder ausgeblendet ist):
  öffentliche Adresse – der Server ruft sich darüber selbst auf –, nur
  HTTPS, Schlüssel getrennt von den Daten, Familie eingeladen, Zwei-Faktor
  für den Admin, Benachrichtigungen erreichen alle, Sicherung aktuell und
  geprüft, Bundesland bzw. Kanton für Feiertage; jeweils mit dem Ort, an dem es sich
  ändern lässt (`GET /api/admin/setup`).

- **Benutzer:** anlegen, Name/Benutzername/Farbe/Beziehung ändern, Admin-Rolle vergeben
  (mindestens ein Admin bleibt immer), Passwort zurücksetzen (meldet die
  Geräte des Mitglieds ab), einzelne Geräte oder alle abmelden, entfernen.
- **Einstellungen:** öffentliche Adresse, Zeitzone und maximale Dateigröße
  gelten sofort und überschreiben die Umgebungsvariablen bzw. Add-on-Optionen;
  ein leeres Feld stellt den Standard wieder her. Das Land der Familie
  (Deutschland, Österreich, Schweiz) bestimmt Notrufnummern, Feiertage und ob
  die deutschen Fristen für Vorsorge, Impfungen und Mutterschutz gelten; das
  Bundesland bzw. der Kanton muss zum Land passen. `FAMIO_TRUST_PROXY` und die
  Home-Assistant-Anmeldung bleiben bewusst nur auf dem Host änderbar.
- **Zurücksetzen** (unten in den Einstellungen):
  - *Einstellungen auf Standard* entfernt alle in der App gesetzten Werte;
    Daten, Mitglieder und Eltern-Code bleiben.
  - *Alle Daten löschen* entfernt Termine, Chats, Listen, Aufgaben, Ämter,
    Dokumente, Fotos, Kinder- und Gesundheitsdaten, Standorte, verbundene
    Kalender (die fremden Kalender bei iCloud & Co. bleiben unberührt) und
    Kalender-Links – auf dem Server und beim nächsten Abgleich auf allen
    Geräten, auch was dort offline geändert wurde. Konten, Einstellungen und
    Zertifikat bleiben; auf Wunsch werden auch alle anderen Mitglieder
    entfernt. Braucht das eigene Passwort und die Eingabe „LÖSCHEN“, steht im
    Audit-Log und lässt sich nicht rückgängig machen – vorher den
    Datenordner sichern.
- **Status:** Version, Laufzeit, Datenbank- und Dateigröße, Einträge,
  angemeldete und gerade verbundene Geräte.

Jedes Mitglied kann außerdem sein Profil (Name, Farbe) ändern und unter
„Meine Geräte“ sehen, wo es angemeldet ist.

App-Icons für alle Plattformen erzeugt `python3 app/tool/make_icons.py`.

## Entwicklung

```sh
# Server lokal (Port 8765, Daten in server/data)
cd server && dart run bin/server.dart

# App
cd app && flutter run -d macos     # oder windows, linux, <android-gerät>

# Tests
(cd packages/famio_shared && dart test)
(cd packages/famio_client && dart test)   # Ende-zu-Ende gegen echten Server
(cd server && dart test)
(cd app && flutter test)
```

In der App als Server-Adresse z. B. `localhost` eintragen (Port 8765 wird
ergänzt). Vom Android-Emulator aus ist der Rechner unter `10.0.2.2` erreichbar.

Unter Windows und Linux läuft Famio je Installation nur einmal (Release- und
Profil-Builds; `flutter run` im Debug-Modus nicht). Ein zweiter Start, auch
über „Öffnen mit“ für eine `.ics`, gibt seine Datei an das laufende Famio und
endet. Windows meldet Famio dafür beim Start unter „Öffnen mit“ an (nur für
den Benutzer, ohne die Standard-App zu ändern), Linux über `MimeType` in der
`.desktop`-Datei von `install.sh`. Geprüft wird das mit
`integration_test/open_file_test.dart`; der Aufruf steht im Kopf der Datei.

### Produktiv- und Entwicklungsumgebung auf einem Mac

| | Produktiv | Entwicklung |
|---|---|---|
| App | „Famio“ (`de.status403.famio`) | „Famio Dev“ (`de.status403.famio.dev`, DEV-Band im Icon und in der App) |
| Installation | `app/tool/mac_install.sh prod [version]` – nur aus einem freigegebenen Release-Ordner | `app/tool/mac_install.sh dev` – baut die Arbeitskopie |
| Server | Docker-Image mit fester Version, Ports 8765/8766 | aus dem Repository gebaut (`docker compose up -d --build`), Ports 8775/8776 |

Beide Apps haben getrennte Daten, Schlüsselbund-Einträge und Server. Auf Android
gibt es dieselbe Trennung als Build-Variante: `flutter build apk --flavor prod`
(Famio) bzw. `--flavor dev` („Famio Dev“, `de.status403.famio.dev`); Tests
auf einem Gerät mit echter Famio nur über `app/tool/android_dev_test.sh`.
Veröffentlichte macOS-Builds sind ad hoc signiert: nach `flutter build macos
--release` und vor dem Zippen `app/tool/sign_macos.sh --adhoc
build/macos/Build/Products/Release/Famio.app`. Das ersetzt jede Signatur im
Bündel, auch die eines lokalen `Signing.xcconfig`, sodass weder Name noch
E-Mail-Adresse noch Team-ID eines Zertifikats im Download stehen.
`mac_install.sh` signiert die App auf diesem Mac danach wieder mit der lokalen
Identität, damit der Schlüsselbund nicht nach jedem Update fragt.
Release-APKs werden mit einem eigenen Schlüssel signiert, wenn
`~/Famio/keys/android/key.properties` (oder `FAMIO_SIGNING`) existiert. Der
Build-Ordner heißt `build.noindex` (mit `build` als Verweis), damit Spotlight
nur die beiden installierten Apps findet. Ende-zu-Ende-Tests laufen in der
Dev-Variante, z. B.:

```sh
FLUTTER_XCODE_FAMIO_APP_NAME="Famio Dev" \
FLUTTER_XCODE_FAMIO_BUNDLE_ID=de.status403.famio.dev \
FLUTTER_XCODE_FAMIO_APP_ICON=AppIconDev \
flutter drive --profile -d macos --driver test_driver/integration_test.dart \
  --target integration_test/admin_flow_test.dart --dart-define=FAMIO_ENV=dev \
  --dart-define=FAMIO_URL=localhost:8775 --dart-define=FAMIO_PASSWORD=…
```

Alle Ende-zu-Ende-Tests, die kein Telefon brauchen (Verwaltung, Funktionen,
Serverumzug, Zwei-Faktor, Zurücksetzen), startet `app/tool/integration_tests.sh
<linux|macos>`: Es baut den Server und richtet für jeden Test einen frischen
Wegwerf-Server ein. Der CI-Lauf nutzt es unter Linux.

## Betrieb

| Variante | Anleitung |
|---|---|
| Docker (NAS, Server) | `docker compose up -d` im Repository, Daten in `./data` |
| Docker hinter **Nginx Proxy Manager** | [deploy/npm/README.md](https://github.com/Dasevo-Digital/Famio/blob/main/deploy/npm/README.md) |
| **Proxmox-LXC** (empfohlen: Debian 13), auch Umzug von Docker | [deploy/lxc/README.md](https://github.com/Dasevo-Digital/Famio/blob/main/deploy/lxc/README.md) – `proxmox-create.sh` |
| Home-Assistant-**Add-on** (Seitenleiste; als Server oder als Client eines vorhandenen Servers) | Add-on-Repository `https://github.com/Dasevo-Digital/Famio` in Home Assistant hinzufügen; Home Assistant baut das Add-on aus dem signierten Server-Paket des Releases (amd64, aarch64): [homeassistant-addon/famio/DOCS.md](https://github.com/Dasevo-Digital/Famio/blob/main/homeassistant-addon/famio/DOCS.md) – ohne Internet: `homeassistant-addon/local/` |
| Home-Assistant-**Integration** (Client: Kalender, To-dos, Sensoren, Standorte; Installation über HACS) | [homeassistant-integration/README.md](https://github.com/Dasevo-Digital/Famio/blob/main/homeassistant-integration/README.md) |
| **LXC** (Proxmox) ohne Docker, systemd | [deploy/lxc/README.md](https://github.com/Dasevo-Digital/Famio/blob/main/deploy/lxc/README.md) |

| Variable | Bedeutung |
|---|---|
| `TZ` / `FAMIO_TIMEZONE` | Zeitzone der Familie (Standard `Europe/Berlin`) |
| `FAMIO_PUBLIC_URL` | Öffentliche HTTPS-Adresse (für Google/iCloud-Kalenderabos) |
| `FAMIO_TRUST_PROXY` | Client-IP aus `X-Forwarded-For` (nur hinter Reverse-Proxy); ohne `FAMIO_TRUSTED_PROXIES` nur von Proxys auf diesem Rechner oder in Docker |
| `FAMIO_TRUSTED_PROXIES` | Adressen oder Netze des Reverse-Proxys, z. B. `192.168.1.50` oder `172.16.0.0/12` (mit Komma getrennt); schaltet `FAMIO_TRUST_PROXY` ein, Angaben anderer Absender zählen nicht. Pflicht für einen Proxy auf einem anderen Rechner im Heimnetz (im Home-Assistant-Add-on: Option `trusted_proxies`) |
| `FAMIO_MAX_UPLOAD_MB` | Maximale Dateigröße (Standard 100) |
| `FAMIO_MAX_STORAGE_MB` | Gesamtes Upload-Speicherbudget der Familie in MB (Standard 5120) |
| `FAMIO_MAX_EXPORT_MB` | Maximale unkomprimierte Datenmenge je Export (1–16384, Standard 4096) |
| `FAMIO_LOCATION_HISTORY_DAYS` | Standard-Aufbewahrung für präzise Standortpunkte (1–365, Standard 7; in der App übersteuerbar) |
| `FAMIO_ALLOW_PRIVATE_CALENDAR_HOSTS` | Private/HTTP-ICS- und CalDAV-Ziele erlauben (Standard `false`; nur für bewusst lokal betriebene Kalender) |
| `FAMIO_ALLOW_PRIVATE_PUSH_HOSTS` | Privaten ntfy-Server oder HTTP-Pushziel erlauben (Standard `false`; sonst ausschließlich HTTPS und keine privaten/Loopback-Ziele) |
| `FAMIO_ACCESS_LOG` | `full` schreibt jede Anfrage ins Protokoll (zur Fehlersuche). Standard: nur Serverfehler, abgewiesene (außer 401/404) und langsame Anfragen (ab 2 s), dazu einmal am Tag eine Zusammenfassung |
| `FAMIO_PORT`, `FAMIO_DATA_DIR` | Port (8765) und Datenverzeichnis |
| `FAMIO_REQUIRE_TLS` | Klartext-API aus dem Netz sperren (Standard `true`; `false` nur befristet für alte Clients) |
| `FAMIO_TLS_NAMES` | Zusätzliche Hostnamen/IP-Adressen für das HTTPS-Zertifikat (Port 8766), z. B. `192.168.1.5,famio.fritz.box` |
| `FAMIO_WEB_DIR` | Ordner der Web-App (Standard: `web/` neben `bin/` im Server-Paket) |
| `FAMIO_METRICS_TOKEN` | Schaltet `/metrics` ein (mindestens 16 Zeichen, als Bearer-Token mitschicken) |

**Überwachung:** Mit `FAMIO_METRICS_TOKEN` liefert der Server unter `/metrics`
Kennzahlen im Prometheus-Format – ohne Namen oder Inhalte: Version, Laufzeit,
Speicher, Mitglieder je Rolle, Zahl der Einträge und Löschmarken, offene
Konflikte, verbundene Geräte, Dateien, Datenbankgröße, fehlerhafte
Kalender-Abos, Sicherungen (Alter, überfällig, Fehler, Prüfergebnis),
Antworten je Statusklasse, Sync-Anfragen und Push-Zustellungen. Aus dem Netz
nur über HTTPS (Port 8766 oder Reverse-Proxy), z. B. für Uptime Kuma („HTTP(s)
– Keyword“ mit Header `{"Authorization": "Bearer …"}`, je ein Monitor auf
`famio_backup_failed 0` und `famio_backup_overdue 0`; Letzteres springt auf 1,
wenn die neueste Sicherung älter als 36 Stunden ist) oder Prometheus
(`authorization: credentials: …`). Ohne Token gibt es den Endpunkt nicht.

**App-Updates über den Server:** Schaltet ein Admin in der Server-Verwaltung
„App-Updates über den Server“ ein, holt der Server die Android-, Windows- und
Linux-Pakete seiner eigenen Version aus dem öffentlichen GitHub-Release und
bietet sie den Apps an (`/api/app-update`). 64-Bit-Handys bekommen ab 2.0.6
das kleinere Paket `…-android-arm64.apk`, alle anderen das für alle Handys.
Ab 2.0.7 lädt das kleine Paket die Modelle für Text- und Barcode-Erkennung
beim ersten Gebrauch einmal über die Google-Play-Dienste (die Bilder bleiben
auf dem Handy); das Paket für alle Handys hat sie eingebaut. Seit 2.0.68
liegen die nativen Bibliotheken komprimiert im Paket und es enthält nur die
drei Sprachen von Famio: rund 17 MB für 64-Bit-Handys und 44 MB für alle
(vorher 34 und 92 MB). Android packt die Bibliotheken bei der Installation
einmal aus. Handys ohne Play-Dienste und alle, die unter Einstellungen →
„Erkennung ohne Google Play“ einschalten, bekommen das Paket für alle Handys
(gebaut mit `-P famioArm64=true`, siehe `app/android/app/build.gradle.kts`).
Hat der Server alle Pakete seiner Version, bekommt jedes Mitglied, auf dessen
Android-, Windows- oder Linux-Gerät noch eine ältere App läuft, einmal die
Mitteilung „Famio X ist da“ (der Server merkt sich, wem er es gesagt hat).
Vorher fragt der Server nirgends
nach. Die Apps zeigen dann auf der Startseite „Famio X ist da“, laden das Paket
vom eigenen Server und installieren es: Android nach einer Bestätigung (beim
ersten Mal „Apps aus dieser Quelle zulassen“), Windows und Linux tauschen die
Dateien und starten neu. Server und App nehmen ein Paket nur an, wenn die Liste
der Prüfsummen die Signatur des Famio-Release-Schlüssels trägt
(`packages/famio_shared/lib/src/release_signature.dart`) und die Prüfsumme
passt – auch ein übernommener Server kann so keinen anderen Code verteilen.
iPhone und Mac folgen mit dem Apple-Entwicklerkonto.

**Veraltete Apps:** Die Apps schicken ihre Version mit (`x-famio-app`, etwa
`2.0.1 ios`). Die Server-Verwaltung zeigt sie je Gerät und listet unter
„Status“ alle Geräte der letzten drei Monate, deren App älter als der Server
ist. Ältere Apps zeigen nicht alles an, was neuere schreiben, und können beim
Speichern Angaben verlieren (zum Beispiel Fotos an Aufgaben). Die App selbst
meldet sich auf der Startseite als veraltet, wo der Server kein Paket anbietet.

**Web-App:** Jeder Server liefert die App unter `/app/` aus (gebaut mit
`app/tool/build_web.sh`, landet in `server/web` und damit in allen
Server-Paketen). `server/web` liegt nicht im Repo; stammt es aus einer
anderen Version als der Server, bricht der Docker-Build ab, damit kein
Paket eine veraltete Web-App mitbringt. Im Browser gilt die normale Anmeldung inkl. Zwei-Faktor; die
Sitzung bleibt nur im geöffneten Tab (nichts im Browser gespeichert). In der
Home-Assistant-Seitenleiste meldet das Add-on an: als Server über den
Home-Assistant-Benutzer, als Client (`mode: client`) mit dem Famio-Konto,
dessen Sitzung das Add-on je Home-Assistant-Benutzer aufbewahrt.

**SQLite-Bibliothek ohne github.com:** Der Build-Hook des Pakets `sqlite3`
lädt seine Bibliothek von github.com. Der Docker-Build bewahrt sie in einem
BuildKit-Cache auf (BuildKit ist ab Docker 23 Standard), der Gitea-Runner und
die Build-Rechner mit `tool/hook_cache.sh` bzw. `tool/release/build_windows.ps1`
in ihrem Benutzerordner. Der Hook prüft die Prüfsumme jeder aufbewahrten Datei
und lädt sie sonst neu.

**Docker-Image ohne root:** Seit 1.0.11 läuft der Server im Image als
Benutzer 65532. Unter Linux deshalb vor dem ersten Start – und einmalig beim
Update von einem älteren Image, das `./data` und `./keys` als root angelegt
hat – im Ordner der `docker-compose.yml` ausführen:
`mkdir -p data keys && sudo chown -R 65532:65532 data keys`. Fehlt das, nennt
der Server beim Start genau diesen Befehl und beendet sich. Mit einem
benannten Docker-Volume statt Ordner ist nichts zu tun. Das Home-Assistant-Add-on bleibt bei root (Build-Argument
`FAMIO_UID=0`), weil der Supervisor `/data` als root bereitstellt.

Beim ersten Start ohne Konto schreibt der Server einen **Einrichtungscode**
ins Log. Er wird bei jeder Ersteinrichtung verlangt, auch direkt im Heimnetz,
damit kein anderes Gerät den frisch gestarteten Server übernehmen kann.

### Automatische Sicherung im laufenden Betrieb

Der Server sichert sich jede Nacht um 3 Uhr (Zeitzone der Familie) selbst,
ohne anzuhalten: SQLite schreibt mit `VACUUM INTO` eine in sich stimmige Kopie
beider Datenbanken nach `backups/` im Datenverzeichnis (anderer Ort:
`FAMIO_BACKUP_DIR=/pfad`, ausschalten: `FAMIO_BACKUP_DIR=off`). Aufbewahrt
werden die letzten 7 Tage und je ein Stand der 4 Wochen davor; Dokumente und
Fotos (`files.db`) nur in den 2 neuesten Ständen, damit der Platz reicht. Die
Sicherung läuft neben dem Server, er bleibt erreichbar, und sie bricht ab,
wenn der freie Platz nicht reicht. Die Kopien
sind mit demselben Datenschlüssel verschlüsselt; zum Wiederherstellen werden
also Sicherung **und** Schlüsseldatei gebraucht. Gleich nach dem Anlegen
prüft der Server jede Sicherung, ohne sie zu verändern: beide Datenbanken mit
dem Schlüssel öffnen, Integrität, Mitglieder vorhanden, jede Datei mit Inhalt,
Vergleich mit dem aktuellen Stand (Ergebnis in `check.json` der Sicherung).
Eine fehlerhafte neue Kopie wird verworfen, bevor die Aufbewahrung alte
Sicherungen entfernt. Fehlen Dateiinhalte schon in den laufenden Daten (etwa
nach dem Wiederherstellen einer älteren Sicherung ohne `files.db`), wird
trotzdem gesichert: Die Kopie zählt als fehlerhaft, der Fehler steht im
Status und in der Einrichtungsliste, und der nächtliche Lauf versucht es bei
gleichem Fehler höchstens alle 6 Stunden erneut. Fehlerhafte Sicherungen
zählen nicht als Tages- oder Wochenstand, bleiben aber so lange wie eine
fehlerfreie; die neueste vollständig geprüfte Sicherung bleibt samt Dateien
immer erhalten. Der Sicherungsordner hält fest, ob er vollständig ist
oder ob die Aufbewahrung seine Dateiinhalte entfernt hat. Fehlen erwartete
Dateiinhalte, schlägt die Prüfung fehl. Für den Sicherungsschritt in der
Einrichtungsliste ist eine aktuelle, vollständig geprüfte Kopie nötig.
In der Server-Verwaltung unter „Status“ stehen letzte Sicherung, Prüfergebnis,
Fehler, „Jetzt sichern“ und „Sicherung prüfen“.

Ob ein Server mit der Sicherung auch wirklich startet, probt Famio einmal im
Monat nach der nächtlichen Sicherung und bei „Sicherung prüfen“: Es kopiert
`famio.db` in einen eigenen Ordner, bringt sie auf den Stand dieser Version,
startet damit einen zweiten Server ohne Netz und ohne Hintergrundarbeit,
meldet dort ein Gerät an, holt alle Einträge und öffnet eine Datei. Danach ist
alles wieder weg; Sicherung und laufende Daten bleiben unverändert. Das
Ergebnis steht im Status, ein Fehler auch in der Einrichtungsliste. Ob auf
einem neuen Rechner der Datenschlüssel vorliegt, kann die Probe nicht wissen:
Er muss getrennt aufbewahrt sein.

Wiederherstellen (Famio vorher stoppen; die bisherigen Datenbanken werden nur
beiseitegelegt, von diesen Ordnern bleiben die drei neuesten). Ist die letzte
Prüfung der Sicherung fehlgeschlagen, warnt das Skript und spielt sie nur nach
Bestätigung im Terminal oder mit `--force` ein:

```sh
systemctl stop famio
sh tool/famio-restore-backup.sh /var/lib/famio/backups/famio-20261006-030000 /var/lib/famio
systemctl start famio
```

Liegt `backups/` im Datenverzeichnis, ist es in Proxmox- und
Home-Assistant-Sicherungen enthalten. Für eine Kopie außer Haus eignet sich
die verschlüsselte Sicherung mit `age`:

### Verschlüsselte Sicherung und Wiederherstellung

Eine Sicherung muss **Daten und Schlüssel** enthalten, aber nicht unverschlüsselt
nebeneinander liegen. Das mitgelieferte Werkzeug nutzt deshalb
[age](https://age-encryption.org/) (authentifizierte Verschlüsselung mit einem
Empfänger-Schlüssel). Den privaten `age`-Schlüssel getrennt aufbewahren;
ohne ihn ist die Sicherung absichtlich nicht wiederherstellbar.

Docker-Beispiel (Famio wird nur für die kurze, konsistente Kopie angehalten):

```sh
brew install age                         # macOS, Linux: apt install age
cd /pfad/zu/Famio
docker compose stop famio
tool/famio-backup.sh create --stopped --data-dir ./data \
  --key-file ./keys/famio.key --recipient age1... \
  --output /sicheres-ziel/famio-$(date +%F).tar.age
docker compose start famio
```

Das Wiederherstellen überschreibt nie automatisch eine laufende Installation:

```sh
tool/famio-backup.sh restore --identity ~/.config/age/keys.txt \
  --input /sicheres-ziel/famio-2026-09-29.tar.age \
  --output /tmp/famio-restore
```

Der Befehl entschlüsselt, prüft alle SHA-256-Werte und schreibt ausschließlich
`/tmp/famio-restore/data` sowie `/tmp/famio-restore/key/famio.key`. Erst nach
einer Sichtprüfung den Famio-Dienst stoppen und diese beiden Verzeichnisse
gezielt übernehmen. Home-Assistant-Nutzer verwenden für reguläre Sicherungen
zusätzlich den verschlüsselten Home-Assistant-Backup-Mechanismus.

Jeder Push auf `main` und jeder Tag läuft durch zwei CIs: Gitea prüft auf
einem eigenen Runner (`.gitea/workflows/ci.yml`, Label `famio-linux`) dasselbe
wie der Pre-Push-Hook unter `.githooks/` (Datenschutz, Versionen,
Formatierung, Analyse und alle Tests); der GitHub-Spiegel baut zusätzlich alle Plattformen
(`.github/workflows/`, von Gitea nicht ausgeführt). Die CI baut dort auch
Server-Binaries für LXC und Docker-Images. Ein Release entsteht
mit `bash tool/release.sh <version>` auf dem Tag: Es baut Web-App und
Server-Paket (Docker), prüft das Update mit `tool/release/smoke.sh` gegen das
Server-Paket der Vorversion, baut macOS (ad hoc signiert) und beide
Android-Pakete, holt Linux- und Windows-Pakete von Build-Rechnern
(`FAMIO_LINUX_BUILD_HOST`, `FAMIO_WINDOWS_BUILD_HOST`; Skripte unter
`tool/release/`), signiert die Prüfsummen, prüft sie wie die Apps
(`packages/famio_shared/tool/verify_release.dart`) und durchsucht alle Pakete
nach privaten Daten (eigene Muster in `FAMIO_PRIVATE_PATTERNS`, außerhalb des
Repositories). Für die produktive Gitea-Veröffentlichung liegen die Artefakte
einschließlich `SHA256SUMS.txt` im Release-Ordner; `tool/sign_release.sh` signiert diese Liste mit dem
Release-Schlüssel (`SHA256SUMS.txt.sig`, Ed25519, privater Teil nur im
Schlüsselbund des Maintainers), `tool/publish_gitea_release.sh` prüft beides
vor dem Upload und legt am Tag `v*` genau die in `SHA256SUMS.txt` genannten
Dateien, die Liste und ihre Signatur ab; die entpackte App und der
Release-Text im selben Ordner bleiben lokal. Vorher prüft
`tool/check_ci.dart`, dass der Gitea-Lauf sowie Tests und Build-Checks des
Tags auf GitHub bestanden haben; ausgelassen wird das nur mit einer
Begründung in `FAMIO_CI_OVERRIDE`. Das Home-Assistant-Add-on baut aus dem
GitHub-Release seiner Version; seine Version in
`homeassistant-addon/famio/config.yaml` folgt deshalb erst, wenn das
GitHub-Release vollständig ist (`bash tool/addon_release.sh <version>`,
danach committen und pushen), sonst schlägt das angebotene Update fehl.
Bekommt der macOS-Build des Tags bei
GitHub gar keinen Rechner (abgebrochen, kein Schritt gelaufen), zählt er als
bestanden, wenn der ganze Testlauf desselben Commits auf `main` grün war und
sein macOS-Job wirklich lief; die Prüfung nennt das in ihrer Ausgabe. Ein
gescheiterter macOS-Build sperrt weiter. Jeden anderen Job ohne Rechner meldet
die Prüfung gesondert; mit `GITHUB_RERUN_TOKEN` (Actions: Lesen und Schreiben)
startet sie den Lauf einmal neu und wartet auf ihn (`FAMIO_CI_WAIT_MINUTES`,
Standard 90). Die
Tokens bleiben ausschließlich in `GITEA_TOKEN`, `GITHUB_TOKEN` (nur
Lesezugriff auf Actions) und `GITHUB_RERUN_TOKEN` außerhalb des
Repositories. Release-Builds, CI und der
Release-Check nutzen dieselbe Flutter-Version (`dart tool/check_versions.dart`
prüft die Workflows, `tool/release.sh` den Mac und die Build-Rechner).

**Sprachen:** Famio spricht Deutsch, Englisch und Spanisch. Ohne Auswahl
folgt die App der Sprache des Geräts (andere Sprachen: Englisch); unter
Einstellungen → Sprache lässt sie sich festlegen.

- App-Texte: `app/lib/l10n/app_de.arb` (Vorlage), `app_en.arb`,
  `app_es.arb`; der Code nutzt `tr.<schlüssel>` (oder
  `context.l10n.<schlüssel>`), Datumsangaben folgen `appLanguage`. Der
  generierte Code entsteht bei `flutter pub get`.
- Kataloge und Meldungen aus `famio_shared`, `famio_client` und dem Server
  (Rollen, Meilensteine, Impfungen, Feiertage, Fehlermeldungen …) sind im
  Code deutsch; die Übersetzungen stehen in
  `packages/famio_shared/lib/src/i18n/en.dart` und `es.dart` (Hook
  `sharedTexts`).
- Der Server antwortet in der Sprache, die App oder Browser im
  `Accept-Language` schicken, und merkt sich die Sprache jedes Mitglieds für
  Push-Nachrichten.
- Android-, iOS- und macOS-eigene Texte (Benachrichtigungskanäle, Widgets,
  Berechtigungen) liegen in `res/values*/strings.xml` und
  `*.lproj/InfoPlist.strings`.
- „Termine erkennen“ (aus Text, Foto oder PDF) liest deutsche, englische und
  spanische Datums- und Zeitangaben („16.10. um 19 Uhr“, „October 16 at
  7 pm“, „16 de octubre a las 19:00“). Mehrdeutiges wie „10/12/2026“ oder
  ein „am“ hinter einer Zahl entscheidet die Sprache des Textes, sonst die
  der App (`app/lib/src/data/event_extract.dart`).
- Tests prüfen, dass alle drei Sprachen vollständig sind
  (`app/test/l10n_test.dart`, `shared_texts_test.dart`,
  `untranslated_test.dart`, `server/test/i18n_test.dart`);
  `dart run tool/l10n_report.dart` (in `app/`) zeigt, ob noch Texte fest im
  Code stehen.

**Was ist neu:** Je Version stehen ein bis acht Punkte in Nutzersprache in
[`app/CHANGELOG.md`](https://github.com/Dasevo-Digital/Famio/blob/main/app/CHANGELOG.md), übersetzt in `CHANGELOG.en.md` und
`CHANGELOG.es.md`. `dart run tool/check_versions.dart` (auch vor jedem Push
und in der CI) verlangt den Abschnitt zur Version in `VERSION` in allen drei
Dateien; `--notes` gibt ihn für den Anfang des Release-Textes aus. Die App
zeigt den Abschnitt nach einem Update einmal an, unter Einstellungen → „Was
ist neu?“ jederzeit.
