# Datenschutzinformationen für Famio

Stand: 1. Januar 2027 · [English](datenschutz.en.md) · [Español](datenschutz.es.md)

## Verantwortlichkeit

Famio ist selbst gehostete Software. Es gibt keinen zentralen Famio-Dienst und
kein vom Projekt betriebenes Benutzerkonto. Verantwortlich für den konkreten
Betrieb, die angelegten Konten und die darin gespeicherten Daten ist die
Person oder Organisation, die den jeweiligen Famio-Server betreibt. Sie muss
den Mitgliedern eine erreichbare Kontaktstelle und, soweit erforderlich,
weitere rechtliche Pflichtinformationen mitteilen.

Wer einen Server für andere Familien betreibt, auch kostenlos und nur für
Freunde, hat zusätzliche Pflichten:
[Famio für andere Familien betreiben](betrieb-fuer-andere.md).

## Verarbeitete Daten

Je nach Nutzung speichert Famio insbesondere Konten und Sitzungen,
Familienbeziehungen, Kalender, Aufgaben, Listen, Nachrichten, Dokumente,
Fotos, Vorräte, Finanzangaben, Kinder- und Gesundheitsdaten sowie genaue
Standortverläufe. Der Server speichert außerdem ein Audit-Log über
sicherheitsrelevante Verwaltungsvorgänge. Welche Kategorien tatsächlich
verarbeitet werden, entscheidet die Familie beziehungsweise der Betreiber.

Datenbank und Dateien des Servers sind verschlüsselt, ebenso seine nächtlichen
Sicherungen. Das Audit-Log schreibt der Server in das Protokoll des Systems
(etwa das Journal), dort gilt dessen Aufbewahrung. Die Geräte halten eine
ebenfalls verschlüsselte lokale Datenbank und einen Dateicache für den
Offlinebetrieb. Ihr Schlüssel bleibt im Schlüsselbund des Geräts; auf iPhone
und iPad sind beide von der Gerätesicherung ausgenommen. Unter Linux ohne
Schlüsselbund liegt der Schlüssel nach Zustimmung in den App-Einstellungen.
Der Schlüsselbund von iPhone und iPad behält Einträge, auch wenn die App
gelöscht wird: Nach einer neuen Installation entfernt Famio beim ersten Start,
was die frühere Installation dort hinterlassen hat (Sitzung, Schlüssel,
Zugang der Standortfreigabe). Beim Server enden deren Zugänge nach 90 Tagen
ohne Nutzung oder sofort über „Meine Geräte“.
Auf Android liegen die Zeilen des Startbildschirm-Widgets „Famio heute“ und
die Zugänge der Hintergrunddienste (eigene Mitteilungen, Standort teilen)
verschlüsselt, mit einem Schlüssel aus dem Android-Keystore; die Zeilen des
Widgets nur, solange es auf dem Startbildschirm liegt.

Unverschlüsselt auf dem Gerät bleiben:

- eine Kopie eines Dokuments, das jemand in einer anderen App öffnet; sie wird
  nach spätestens einer Stunde beim nächsten Aufräumen entfernt;
- ein „Bericht für den Arzt“ als PDF: Famio erstellt ihn auf dem Gerät, ohne
  den Server. Auf Telefonen liegt zum Teilen eine Kopie bereit, die nach
  spätestens einer Stunde beim nächsten Aufräumen entfernt wird; am Computer
  und im Browser landet er nur dort, wo man ihn speichert;
- Fotos und Dateien, die Kamera, Dateiauswahl, Scanner und „Teilen“ für
  Famio ablegen; Famio löscht sie beim Abmelden und beim nächsten Start,
  sobald sie älter als eine Stunde sind (unter Linux liegen auf das Fenster
  gezogene Dateien bis dahin in einem Ordner, den nur der Nutzer öffnen kann);
- zwischengespeicherte Kartenkacheln, auf dem iPhone die Orte der Familie für
  Ortsmeldungen und die Koordinaten des Wetterorts;
- Texte angezeigter Mitteilungen, wenn „Inhalte anzeigen“ eingeschaltet ist;
  bei Erinnerungen an Medikamente und Kinder nennen sie Namen;
- auf iPhone und iPad, was über „Teilen“ aus einer anderen App an Famio geht,
  bis Famio es übernimmt, höchstens einen Tag;
- wann die letzten fünf Mitteilungen angetippt wurden und ob Famio dabei offen
  war, ohne ihren Inhalt; beim Abmelden löscht Famio das;
- die Texte der Live-Aktivitäten (iPhone) und Live-Updates (Android), solange
  sie zu sehen sind (siehe unten).

**Ort in Fotos.** Handys notieren in Fotos oft, wo sie entstanden sind. Bei
Fotos aus der Kamera und „Aus der Galerie“ verkleinert Famio das Bild auf dem
Handy und entfernt diese Angabe vor dem Hochladen. Was man als „Datei“, am
Computer, im Browser oder über „Teilen“ auswählt, bleibt das Original, mit
allen Angaben darin; wer es in der Familie sieht, kann auch diese lesen.

Live-Aktivitäten und Live-Updates zeigen auf dem Sperrbildschirm, also ohne
Entsperren, was gerade läuft: Timer des Kinder-Protokolls (Schlaf, Stillen,
Spaziergang), Kochtimer, den eigenen SOS-Alarm und den eigenen Weg mit „Bin
unterwegs“. Namen und Art zeigen sie nur, wenn auf dem Gerät „Namen auf dem
Sperrbildschirm“ eingeschaltet ist (standardmäßig aus), „Inhalte anzeigen“
eingeschaltet und die App-Sperre aus ist; sonst nur „Famio – Timer läuft seit
14:05“ oder „SOS-Alarm läuft“. Sie folgen den Rechten der Einträge:
Ein Gerät zeigt nur Timer, die es sehen darf. Famio nutzt dafür keinen
Push-Dienst von Apple oder Google: Die App startet, ändert und beendet sie
selbst, solange sie läuft. Wird ein Timer auf einem anderen Gerät gestoppt,
verschwindet er hier beim nächsten Abgleich, während Famio läuft, sonst unter
Android nach spätestens zwölf Stunden; iOS zeigt ihn dann nur abgeschwächt
und beendet ihn nach acht Stunden. Sie lassen sich
je Gerät unter Einstellungen → Dieses Gerät ausschalten, beim Abmelden enden
sie.

Gesundheitsdaten (Medikamente, Kinderdaten mit Notfallangaben und Protokoll,
Schwangerschaften und Dokumente der Kategorie Gesundheit) erhalten nur
Erwachsene und ausdrücklich ausgewählte Personen. Fotos an Einträgen des
Kinder-Protokolls, etwa von einem Ausschlag, folgen denselben Regeln. Dienstkonten, etwa für Home Assistant oder eine
Wandanzeige, erhalten sie nie, Kinderkonten nur, wenn sie ausgewählt sind.
Vertrauliche Termine sehen Gäste und Kinderkonten nur, wenn sie beteiligt sind;
Dienstkonten erfahren nur die belegte Zeit. Mitteilungen nennen sie ohne Titel.
Einträge des Familien-Eingangs (oft gescannte Briefe) erhalten Kinderkonten nur,
wenn sie beim Ablegen „Auch für Kinder sichtbar“ bekommen haben, und immer, was
sie selbst abgelegt haben; Gäste und Dienstkonten erhalten den Eingang nie.
Administratoren können Konten und Passwörter verwalten und dadurch technisch
Zugang zu Familiendaten erlangen; entsprechende Vorgänge erscheinen im
Audit-Log. Sie können außerdem den Standortverlauf jedes Mitglieds abrufen und
die Daten der ganzen Familie exportieren (siehe unten). Wer Famio über die
Seitenleiste von Home Assistant zum ersten Mal öffnet, ist zunächst Gast, bis
ein Administrator die Rolle festlegt.

Ist jemand als abwesend eingetragen, sieht die gewählte Vertretung in dieser
Zeit Aufgaben, die nicht die ganze Familie sieht, nur, wenn die abwesende Person
selbst zugestimmt hat. Was nur sie selbst sieht, sieht die Vertretung nie. Trägt
jemand anderes die Abwesenheit ein oder ändert sie, bekommt die abwesende Person
eine Mitteilung.

Unter „Kalender verbinden“ lassen sich auf iPhone, iPad und Android Kalender
des Geräts auswählen, etwa der von der Arbeit. Famio liest sie nur auf dem
Gerät und trägt nichts ein; dafür fragt das Betriebssystem nach dem Zugriff auf
die Kalender (iOS kennt zum Lesen nur den vollen Zugriff). An den eigenen
Famio-Server gehen allein die belegten Zeiten der nächsten acht Wochen und wann
sie zuletzt gelesen wurden. Aufeinanderfolgende Zeiten werden zusammengefasst.
Titel, Orte, Teilnehmer, Notizen und die Namen der Kalender verlassen das Gerät
nicht, und der Server speichert nichts anderes, auch wenn eine App es schickt.
Erwachsene und Kinderkonten sehen die Zeiten als „Belegt“; Gäste,
Betreuungszugänge und Dienstkonten erhalten sie nicht. Ändern kann sie nur, wer
sie teilt. Welche Kalender ausgewählt sind, merkt sich Famio nur auf diesem
Gerät: ihre Kennungen in den Einstellungen der App, Namen und Konten im
Schlüsselspeicher des Betriebssystems. Auf einem neuen Gerät wählt man sie neu
aus.

Ein Betreuungszugang, etwa für Babysitter, Großeltern oder Nachbarn, ist ein
Gastkonto für eine Betreuung von höchstens 31 Tagen, die bis zu 60 Tage im
Voraus beginnen kann; das Konto besteht vom Beitritt bis zum Ende der
Betreuung. Es erhält über den Abgleich keine Familiendaten, sondern nur eine
Übersicht, die der Server bei jedem Abruf neu zusammenstellt. Bis zum Beginn
der Betreuung enthält sie nur den Zeitraum und die Namen der ausgewählten
Kinder. Ab dem Beginn kommen ihre Termine im Zeitraum, ausgewählte Kontakte und
die Notrufnummern hinzu. Notfallangaben der Kinder (Gesundheitsdaten wie
Allergien, Vorerkrankungen und Kinderarzt) und Medikamentenpläne enthält sie
nur, wenn ein erwachsener Administrator sie beim Einrichten ausdrücklich
auswählt. Geteilt wird nur, was der einrichtende Administrator (oder, falls er
keiner mehr ist, jeder erwachsene Administrator) selbst sehen darf; was jemand später
weniger Personen zeigt, entfällt sofort. Vertrauliche Termine stehen nur
darin, wenn die betreuende Person selbst beteiligt ist. Für den Offlinebetrieb
liegt die letzte Übersicht in der verschlüsselten lokalen Datenbank. Damit die
App vor dem Speichern sagen kann, ob ein Eintrag auf dieser Übersicht steht,
erfahren die Apps der Erwachsenen Zeitraum und Umfang der laufenden, geplanten
und angebotenen Betreuungszugänge, auch wenn sie nicht Administratoren sind, von
einzeln ausgewählten Einträgen aber nur die, die sie selbst sehen.

## Aufbewahrung und Löschung

- Sitzungen laufen nach 90 Tagen Inaktivität ab und können je Gerät widerrufen
  werden. Der Mitteilungsdienst eines Android-Telefons hat einen eigenen Zugang;
  er endet mit der Anmeldung der App auf diesem Telefon.
- Werden Kalender-App-Passwörter gelöscht, etwa bei einem neuen Passwort, hebt
  der Server Prüfwerte davon bis zu 180 Tage auf. So erkennt er Kalender-Apps,
  die noch mit dem alten anfragen, und sperrt deshalb niemanden aus.
- Ist der Bereich Standort in der Server-Verwaltung ausgeblendet, nimmt der
  Server keine Positionen an, und die Telefone pausieren das Teilen.
- Der Standortverlauf ist auf 1 bis 365 Tage einstellbar; Standard sind sieben
  Tage. Die zuletzt gemeldete Position bleibt gespeichert, bis eine neue kommt,
  das Teilen pausiert oder das Konto gelöscht wird. Wird Famio auf dem Telefon
  abgemeldet, verschwindet sie ebenfalls, sofern kein anderes Gerät des
  Mitglieds teilt; außerhalb eines Zeitplans für das Teilen ist sie nicht zu
  sehen. Gerätename und Zeitpunkt der letzten Meldung jedes teilenden Geräts
  behält der Server so lange wie den Standortverlauf; teilen mehrere Geräte
  eines Mitglieds, zählt das zuletzt eingeschaltete.
- „Ankunft erwarten“ an einem Ort richten nur Erwachsene ein, und nur sie
  sehen es. Der Server wertet dafür die Positionen aus, die das Handy der
  Person ohnehin teilt; ist sie bis zur Uhrzeit nicht dort gewesen, erfahren
  es die übrigen Erwachsenen, die Orts-Mitteilungen nicht abgeschaltet haben,
  einmal am Tag (ist es unklar, mit dem Grund). Nicht an Feiertagen, im
  Urlaub, bei einer Abwesenheit oder wenn der Standort-Zeitplan das Teilen
  in dieser Zeit nicht ganz abdeckt. Weil dabei ausgewertet wird, wo jemand
  war, erwarten die Ankunft eines Erwachsenen nur er selbst oder ein Admin
  (die den Standortverlauf ohnehin sehen dürfen); richtet jemand anderes das
  für ihn ein, bekommt er einmal eine Mitteilung. Zusätzlich speichert der
  Server je Erwartung und Tag nur eine Markierung ohne Position, ob Bescheid
  gesagt wurde, und löscht sie nach zwei Tagen.
- Der Server sichert seine Datenbank jede Nacht verschlüsselt und behält sieben
  tägliche und vier wöchentliche Sicherungen. Gelöschte Einträge und ältere
  Positionen sind darin noch bis zu etwa fünf Wochen enthalten.
- Konfliktkopien, die beim gleichzeitigen Bearbeiten auf zwei Geräten
  entstehen, enthalten die vollständige ältere Fassung, auch von
  Gesundheitsdaten. Sie sehen nur die beiden Beteiligten, und sie werden nach
  60 Tagen entfernt. Löschmarkierungen für den Geräteabgleich ohne Inhalt
  bleiben 180 Tage, zugestellte Hinweise der eigenen Push-Verbindung drei
  Tage.
- Beim Abmelden werden lokale Datenbank, Cache und Anmeldedaten des Geräts
  gelöscht. Sind noch Änderungen nicht auf dem Server, weil der letzte
  Abgleich nicht klappt oder der Server sie zurückhält, fragt die App vorher
  nach. Endet die Sitzung auf anderem Weg (neues Passwort auf einem anderen
  Gerät, „Überall abmelden“), während noch Änderungen warten, bleiben nur
  diese Änderungen verschlüsselt auf dem Gerät; die übrigen Daten der Familie
  löscht die App. Meldet sich dasselbe Konto am selben Server wieder an, lädt
  die App alles neu und überträgt sie. Meldet sich ein anderes Konto oder an
  einem anderen Server an, verwirft man sie auf der Anmeldeseite oder sind
  14 Tage vergangen, werden sie gelöscht. Hat der Server das Konto entfernt,
  behält die App nichts.
- Lässt sich die lokale Datenbank nicht öffnen (etwa beschädigt), legt die
  App sie verschlüsselt beiseite und lädt alles neu. Die beiseitegelegte
  Kopie wird beim Abmelden, bei der Anmeldung eines anderen Kontos und nach
  30 Tagen gelöscht.
- Belegte Zeiten aus den Kalendern eines Geräts löscht der Server, wenn man das
  Teilen ausschaltet, sich auf dem Gerät abmeldet, ihm den Zugriff auf die
  Kalender entzieht (sobald Famio dort wieder läuft) oder das Konto gelöscht
  wird. Meldet sich das Gerät nicht mehr, etwa weil es verloren ging, zeigen die
  Apps sie nach 14 Tagen nicht mehr an, und nach 30 Tagen löscht sie der Server.
- Administratoren können die Familiendaten serverseitig löschen. Diese
  Löschung wird beim nächsten Abgleich auf die Geräte übertragen. Verbindungen
  zu Listen-Apps, Paperless-ngx, PhotoVault und dem E-Mail-Postfach werden
  vorher getrennt, damit deren Einträge nicht zurückkommen.
- Ein Betreuungszugang endet zum gewählten Zeitpunkt von selbst; ein
  Administrator kann ihn früher beenden oder verlängern. Dann entfernt der
  Server das Konto wie bei einer Kontolöschung und benachrichtigt die
  Administratoren. Er behält nur die zufällige Kennung des Kontos mit dem
  Zeitpunkt des Endes, damit Anfragen, die noch unterwegs sind, nichts mehr
  erhalten. Die App löscht die Übersicht, sobald das Ende erreicht ist, auch
  ohne Verbindung, und alles Übrige, sobald sie den Server das nächste Mal
  erreicht.
- Erwachsene und Gäste können ihr Konto in der App selbst löschen;
  Kinderkonten entfernt ein Erwachsener in der Server-Verwaltung.
- Wird ein Konto gelöscht, entfernt der Server dessen Notfallangaben und alle
  Einträge, die nur diese Person sehen konnte, etwa private Notizen, Dokumente
  samt Dateien und Gesundheitsdaten; auch aus dem Papierkorb.
  Daten von Kindern bleiben als Daten der Familie erhalten. Was außer der
  Person kein Erwachsener sehen konnte, sehen danach die übrigen
  Sorgeberechtigten des Kindes; gibt es keine, alle Erwachsenen und wer sonst
  ausgewählt war. Damit die anderen Geräte des Kontos das erfahren, merkt sich
  der Server Prüfwerte ihrer Sitzungen bis zu 90 Tage. Vorhandene
  Sicherungen enthalten die gelöschten Daten bis zu ihrem Ablauf weiter.
- Einzelne gelöschte Aufgaben, Termine, Notizen und Dokumente werden mit ihren
  Anhängen bis zu 30 Tage im serverseitigen Papierkorb aufbewahrt. Mitglieder
  sehen nur Löschstände, die sie nach ihren aktuellen Rechten noch sehen dürfen;
  die Wiederherstellung benötigt außerdem Schreibrechte. Nach Ablauf sind sie
  nicht mehr abrufbar und werden bei der regelmäßigen Bereinigung entfernt.
  Ein vollständiges administratives Löschen der Familiendaten leert auch den
  Papierkorb. Löschmarkierungen für den Geräteabgleich, Konfliktkopien und
  Sicherungen sind davon getrennt.
- Bei ausdrücklich angeforderter Bestätigung einer Zuständigkeit werden die
  Rückmeldung, die zuständige Person und der Bezug zur konkreten Aufgabe oder
  Fahrt gespeichert. Sie sind nur für die berechtigten Betrachter des
  zugehörigen Eintrags sichtbar. Erinnerungen an offene Zusagen sind optional
  und folgen den vorhandenen Push- und Ruhezeiteinstellungen.
- Sicherungen und Kopien in externen Kalender-, Cloud- oder Push-Diensten
  müssen beim jeweiligen Betreiber gesondert gelöscht werden.

## Netzwerkverbindungen und Empfänger

**Eigener Famio-Server.** App und Browser übertragen die zur Synchronisation
benötigten Familien-, Konto- und Gerätedaten an den vom Betreiber bestimmten
Server. HTTPS ist Standard. Ein öffentlicher Reverse-Proxy oder Hostinganbieter
kann technisch Verbindungsdaten verarbeiten.

**OpenStreetMap oder eigener Kartenserver.** Beim Öffnen der Karte werden
Kacheln für den betrachteten Ausschnitt geladen. Der Kartenanbieter erhält die
IP-Adresse und Kachelkoordinaten; daraus lässt sich der betrachtete Bereich
ableiten. Weil die Familienkarte den Positionen der Mitglieder folgt und die
Karte eines SOS-Alarms nah heranzoomt, verrät das ungefähr, wo sich jemand
aufhält. Die Web-App schickt dabei zusätzlich die Adresse des Famio-Servers
(ohne Pfad) als Referer mit, weil OpenStreetMap Browser-Anfragen ohne Referer
ablehnt. Ein eigener Kartenserver hält diesen Abruf im eigenen Betrieb.

**Schriften der Web-App.** Emojis und Schriftzeichen anderer Sprachen lädt die
Web-App vom eigenen Famio-Server, nicht von Google. Für chinesische,
japanische und koreanische Zeichen holt der Server die passende Schriftdatei
einmal bei Google Fonts und hält sie danach selbst vor; Google sieht dabei
nur die Adresse des Servers, nicht die der Familie.

**Open-Meteo.** Wetter ist pro Gerät opt-in. Übertragen werden auf 0,01 Grad
gerundete Koordinaten des Orts „Zuhause“ (ohne ihn die des ersten Orts) sowie die
technisch notwendige IP-Adresse. Der Anbieter kann Anfragen nach seinen eigenen
Regeln protokollieren.

**Text- und Barcode-Erkennung (Android).** Termine aus Fotos und der
Barcode-Scanner werten die Bilder auf dem Handy aus; Bilder verlassen das
Handy dafür nicht. Ein Foto oder Scan eines Termins kommt nur als Anhang auf
den eigenen Famio-Server, wenn beim Übernehmen „Original an den Terminen
speichern“ eingeschaltet bleibt. Im kleinen Paket für 64-Bit-Handys kommen die
Erkennungsmodelle von den Google-Play-Diensten, die sie beim ersten Gebrauch
einmal herunterladen; dabei sieht Google die Anfrage des Handys wie bei jedem
anderen Download aus Google Play. Unter Einstellungen → „Erkennung ohne Google
Play“ gibt es ein Paket mit eingebauten Modellen. Laut Google sendet ML Kit
aber auch mit eingebauten Modellen Diagnose- und Nutzungsdaten an Google:
Gerät, App-Version, Leistungswerte und eine Kennung der Installation, nicht
die Bilder oder erkannten Texte. Der Dokumentenscanner kommt immer von den
Google-Play-Diensten. Auf iPhone und iPad erkennt Apples Vision Text und
Barcodes auf dem Gerät, ohne etwas zu senden.

**SMS beim SOS-Alarm.** Ist „SMS ohne Internet“ eingeschaltet und das Handy ohne
Verbindung (oder Famio ohne Server), geht der Alarm mit Name und Position als SMS über den
Mobilfunkanbieter an die gewählten Nummern. Android schickt sie selbst; auf
iPhone und iPad öffnet Famio das Nachrichtenfenster von iOS mit der fertigen
SMS, und sie geht erst nach einem Tipp auf „Senden“ hinaus. Ob iOS sie als
SMS oder als iMessage über Apple verschickt, entscheidet iOS.

**Open Food Facts.** Eine Barcode-Suche im Vorrat überträgt den gescannten
Barcode, die Suche nach Nährwerten (nach einmaliger Zustimmung je Gerät) die
Suchbegriffe, jeweils mit der technisch notwendigen IP-Adresse, an
`world.openfoodfacts.org`.

**Rezept-Import.** Wer ein Rezept von einer Webseite übernimmt, ruft diese Seite
auf: die App direkt, die Web-App über den Famio-Server. Lehnt die Seite den Abruf
der App ab oder liefert sie kein Rezept, versucht die App es noch einmal und
bittet dann den Famio-Server, die Seite zu holen; der eigene Server erfährt dabei
die Adresse der Seite. Das Foto des Rezepts holt immer der Server und speichert
es wie einen Upload. Der Anbieter der Seite sieht dabei die IP-Adresse von Gerät
oder Server, sonst nichts.

**ntfy.** Nur nach Einrichtung. Der eingestellte ntfy-Server erhält das
geheime Thema, die IP-Adresse und mindestens einen knappen Hinweis; auch dieser
nennt bei manchen Mitteilungen einen Namen („SOS von …“, „… kommt“). Wenn
„Details“ aktiviert ist, wird die eigentliche Benachrichtigung übertragen, etwa
Ankünfte an Orten, Fahrtziele mit Ankunftszeit oder Chat-Texte. Dazu kommt ein
Verweis zum Antippen mit einer zufälligen Kennung der Benachrichtigung, auch
ohne „Details“. Was Famio damit öffnet (etwa eine Aufgabe oder einen Chat),
erfährt nur die App des Empfängers von dessen Famio-Server, solange die
Benachrichtigung dort gespeichert ist; die Kennung verrät weder den Eintrag noch,
wer wem schreibt. Der öffentliche
Dienst ntfy.sh hält Nachrichten laut eigener Datenschutzerklärung bis zu zwölf
Stunden vor und stellt sie auf Handys über Google (FCM) beziehungsweise Apple
zu. Auf dem iPhone ist ntfy ohne Apple Push der einzige Weg für Mitteilungen im
Hintergrund, auch für SOS-Alarme. Ein eigener ntfy-Server hält das im eigenen
Betrieb.

**Web Push.** Im Browser erhält der Push-Dienst des Browsers (Google, Mozilla,
Apple oder Microsoft) die verschlüsselte Mitteilung, ihre Dringlichkeit und die
öffentliche Adresse des Famio-Servers; den Inhalt kann er nicht lesen.

**Kalenderdienste.** ICS-Abos, CalDAV und Google Calendar werden nur nach
Einrichtung verwendet. Dabei verlassen Termine beziehungsweise Zugangsdaten
den Famio-Server im für die Funktion erforderlichen Umfang. Als vertraulich
markierte Famio-Termine werden nicht in Kalenderabos veröffentlicht.

**Versionsprüfung.** Nur wenn ein Administrator in der Server-Verwaltung „Nach
neuer Version suchen“ antippt, fragt seine App die öffentliche Release-Liste
des Projekts bei GitHub ab. Dabei werden keine Famio-Daten übertragen; GitHub
sieht die IP-Adresse des Geräts. Wird zusätzlich die Updateverteilung über den
Famio-Server ausdrücklich aktiviert, ruft der Server die Release-Liste und die
zugehörigen Installationsdateien bei GitHub ab. Unvollständige Downloads werden
im Hintergrund erneut versucht. Dabei sehen GitHub und seine Downloadserver die
IP-Adresse des Famio-Servers; Famio-Inhalte werden nicht übertragen. Ohne diese
Aktivierung führt der Server diese Abfragen nicht durch.

**Bring! und Microsoft To Do.** Nur wenn ein Mitglied sein Konto verbindet
und Listen zuordnet. Dann überträgt der Famio-Server die Einträge der
zugeordneten Listen (bei Aufgaben Titel, Notiz, Fälligkeit und Erledigt-
Status; bei Einkaufslisten Artikel, Menge und Abgehakt-Status) an Bring!
(Bring! Labs AG, Schweiz) beziehungsweise Microsoft (Microsoft Graph) und
holt Änderungen von dort ab. Gespeichert werden nur Anmelde-Token, nicht
das Passwort. Die Anbindung an Bring! nutzt eine nicht offiziell
dokumentierte Schnittstelle. Eine Familie kann die Funktion in der
Server-Verwaltung ganz abschalten; das Trennen eines Kontos löscht die
Token und Zuordnungen auf dem Famio-Server.

**Paperless-ngx und PhotoVault.** Nur wenn ein Administrator sie verbindet.
Der Famio-Server holt dann mit dem hinterlegten Zugang Dokumente samt Dateien
aus Paperless-ngx (auch solche der Kategorie Gesundheit) beziehungsweise Fotos
und Geburtstage aus PhotoVault und zeigt sie den gewählten Mitgliedern. An
PhotoVault gibt Famio außerdem die Fotos des Familien-Chats mit Name des
Absenders und Zeitpunkt weiter, wenn das eingestellt ist.

**E-Mail-Eingang.** Nur wenn ein Administrator ein Postfach einrichtet. Der
Famio-Server meldet sich dann alle fünf Minuten verschlüsselt (TLS) beim
angegebenen Mailserver an und liest neue, ungelesene Mails. Mails freigegebener
Absender übernimmt er mit Betreff, Text, Absender, Datum und Anhängen als
Eintrag in den Familien-Eingang, im Namen des zugeordneten Mitglieds, und
markiert sie im Postfach als gelesen; die Mails bleiben dort, Famio löscht
nichts. Von Mails anderer Absender liest der Server nur Absender, Betreff,
Datum, Message-ID und die Prüfergebnisse des Mailservers und lässt sie
unberührt. Der Server merkt sich von jeder angesehenen Mail ihre Nummer im
Ordner, einen Prüfwert aus Message-ID, Absender, Datum und Betreff und das
Ergebnis, damit keine Mail zweimal übernommen wird, und vergisst das nach einem
Jahr, sobald die Mail nicht mehr ungelesen im Postfach liegt. Benutzername und Passwort des Postfachs liegen in der verschlüsselten
Datenbank des Famio-Servers und gehen an keine App; das gespeicherte Passwort
gilt nur für denselben Server und Benutzernamen. Die Absenderadresse einer Mail
lässt sich fälschen: Famio verlässt sich auf die Prüfung des empfangenden
Mailservers (SPF, DKIM, DMARC). Es zählt nur das oberste Prüfergebnis des
eingetragenen prüfenden Mailservers; ist keiner eingetragen, legt Famio keine
Mail ab.

**Home Assistant.** Ein Dienstkonto für Home Assistant erhält Positionen,
Termine (vertrauliche nur als belegte Zeit), Aufgaben, Listen, Finanzen und den
Familien-Chat, aber keine Gesundheitsdaten, Dokumente und keinen Eingang. Home
Assistant speichert diese Werte in seinem eigenen Verlauf (Recorder) nach
seinen Einstellungen; Famio kann sie dort nicht löschen. Im Modus „client“
speichert das Add-on die Sitzungen der Seitenleiste unverschlüsselt in seinem
Datenordner, der zu den Sicherungen von Home Assistant gehört.

**OpenID Connect.** Bei aktivierter Anmeldung über einen Identitätsanbieter
werden Browser, Famio-Server und der konfigurierte Anbieter miteinander
verbunden. Der Anbieter verarbeitet die zur Anmeldung erforderlichen Konto-
und Verbindungsdaten.

**Eigene Push-Verbindung.** Famios direkte Push-Variante hält eine Verbindung
zwischen Gerät und eigenem Famio-Server und verwendet keinen fremden
Pushanbieter. Auf iOS ist Hintergrundzustellung ohne Apple Push eingeschränkt.
Welche Arten von Mitteilungen ein Mitglied abgeschaltet hat, speichert der
Server zu seinem Konto. Mitteilungen dieser Arten verschickt er auf keinem Weg,
auch nicht an ntfy oder Browser, und legt sie nicht für die Geräte ab. Die
Geräte halten die Wahl für die Mitteilungen vor, die sie selbst zeigen, je
Konto und Server, und löschen sie beim Abmelden.

## Famio ohne Server

In den Apps lässt sich Famio auch ohne Server nutzen. Dann bleiben alle
Einträge und Dateien ausschließlich auf diesem Gerät, in derselben
verschlüsselten Datenbank und demselben verschlüsselten Dateispeicher wie sonst
für den Offlinebetrieb. Es gibt kein Konto und keine Anmeldung; weitere
Familienmitglieder sind nur Profile auf diesem Gerät. Chat, Standort,
Mitteilungen von einem Server, Kalender-Abos und Verbindungen zu anderen
Diensten gibt es in diesem Modus nicht. Verbindungen nach außen entstehen nur
durch Funktionen, die das Gerät selbst nutzt (etwa Karten, Wetter, Vorrat oder
Rezept-Import, siehe oben). Verantwortlich für diese Daten ist, wer die App so
nutzt.

Auch hier lassen sich Kalender des Geräts auswählen. Ihre Termine zeigt Famio
dann mit Titel im eigenen Kalender an; sie bleiben nur im Arbeitsspeicher und
kommen weder in die Datenbank noch in eine Sicherung.

Weil die Daten nicht in der Gerätesicherung landen, lässt sich unter
Einstellungen → „Famio ohne Server“ eine Sicherung erstellen. Sie enthält alle
Einträge und Dateien und ist mit einem selbst gewählten Passwort verschlüsselt
(SQLite3MultipleCiphers mit ChaCha20-Poly1305, Schlüssel aus dem Passwort per
PBKDF2-SHA256). Gespeichert wird sie dort, wo man sie ablegt, etwa in der
Dateien-App oder einem Cloud-Speicher; dort gelten dessen Bedingungen für die
verschlüsselte Datei. Ohne das Passwort lässt sie sich nicht öffnen. „Alle
Daten auf diesem Gerät löschen“ entfernt Datenbank und Dateien von diesem
Gerät; gespeicherte Sicherungen bleiben, wo sie abgelegt wurden.

Auf Wunsch sichert Famio dort auch automatisch: Wird die App geöffnet und ist
die letzte automatische Sicherung mindestens sieben Tage alt, legt sie eine
neue, ebenso verschlüsselte Datei in einen selbst gewählten Ordner. Der Ordner
kann in einer Cloud liegen; dann gelten deren Bedingungen für die
verschlüsselte Datei. Ihr Name enthält das Datum und eine zufällige Kennung
des Geräts. Famio behält die drei neuesten automatischen Sicherungen dieses
Geräts und löscht nur eigene ältere, sobald die neue im Ordner geprüft ist. Das
Passwort liegt dafür im Schlüsselbund dieses Geräts, ohne Schlüsselbund gibt es
die Funktion nicht. Ausschalten oder „Alle Daten auf diesem Gerät löschen“
entfernt es dort; die Dateien im Ordner bleiben liegen.

Meldet man sich später an einem Server an, bleiben die Daten verschlüsselt auf
diesem Gerät liegen; an den Server gehen sie nicht. Die Anmeldeseite weist
darauf hin und kann sie wieder öffnen oder löschen, bei einer laufenden
Anmeldung löscht man sie unter Einstellungen → „Dieses Gerät“. Eine Kopie, die
sich nicht öffnen ließ und beiseitegelegt wurde, bleibt bis dahin ebenfalls
liegen, weil es keine andere gibt.

## Keine projektseitige Telemetrie

Famio enthält keine projektseitige Nutzungsanalyse, Werbung oder automatische
Absturzübermittlung. Vom Betreiber ergänzte Reverse-Proxys, Kalender-, Karten-,
Push- oder Identitätsdienste können eigene Protokolle führen.

## Export, Auskunft und Berichtigung

Jedes Mitglied kann unter Einstellungen → „Meine Daten exportieren“ selbst eine
ZIP-Datei mit allen Daten erstellen, die es in Famio sehen kann, einschließlich
seiner Dateien und seines Standortverlaufs (Passwort-Bestätigung). Ein
erwachsener Administrator kann in der Server-Verwaltung die Daten der ganzen
Familie exportieren, etwa für einen Umzug auf einen anderen Server. Dieser
Export ist eine vollständige Sicherung: Er enthält auch private Einträge,
Direktnachrichten und Gesundheitsdaten anderer Mitglieder sowie letzte
Positionen und SOS-Alarme, aber keine Standortverläufe. Er steht im Audit-Log,
und die anderen Erwachsenen bekommen eine Mitteilung. Beide Exporte sind nicht
verschlüsselt. Die Datei wird auf
dem Server nur kurz für den Download angelegt und danach gelöscht. Für
Berichtigung und Löschung sowie weitere Auskünfte wenden sich Mitglieder an den
Betreiber ihres Famio-Servers. Das Famio-Projekt besitzt keinen Zugriff auf
eine selbst gehostete Installation und kann deren Inhalte weder lesen noch
löschen.
