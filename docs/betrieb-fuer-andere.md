# Famio für andere Familien betreiben: Rechte und Pflichten

Stand: 26. Dezember 2026 · [English](betrieb-fuer-andere.en.md) · [Español](betrieb-fuer-andere.es.md)

Famio ist für die eigene Familie auf dem eigenen Server gedacht. Wer einen
Server für andere Familien betreibt, auch kostenlos und nur für Freunde,
übernimmt Verantwortung für deren Daten: Gesundheit, Kinder, Standorte,
Nachrichten, Finanzen. Diese Seite fasst zusammen, was das bedeutet.

Sie ist eine Orientierung und **keine Rechtsberatung**. Grundlage ist die
Datenschutz-Grundverordnung (DSGVO). Was nur in Deutschland gilt, ist so
gekennzeichnet. In der Schweiz und außerhalb der EU gelten eigene Gesetze. Lass
dich im Zweifel vor der ersten fremden Familie fachlich beraten.

## Das Wichtigste

- **Ein Server je Familie.** Famio kennt je Server genau eine Familie. Zwei
  Familien auf demselben Server sähen gegenseitig ihre Daten.
- **Der Betreiber kann mitlesen.** Die Verschlüsselung schützt Datenträger und
  Sicherungen vor Dieben, nicht vor der Person, die den Server betreibt.
- **Die Pflichten der DSGVO gelten in der Regel auch für Privatpersonen**, die
  anderen einen Server bereitstellen.
- **Nur nichtkommerziell.** Mehr erlaubt die [Lizenz](../LICENSE) nicht.

## Für wen das gilt

Wer Famio nur für die eigene Familie betreibt, fällt in der Regel unter die
Haushaltsausnahme: Für ausschließlich persönliche oder familiäre Tätigkeiten
gilt die Verordnung nicht
([Art. 2 DSGVO](https://dsgvo-gesetz.de/art-2-dsgvo/)). Wer anderen die Mittel
dafür bereitstellt, ist laut
[Erwägungsgrund 18](https://dsgvo-gesetz.de/erwaegungsgruende/nr-18/) davon
nicht erfasst.

Ob ein enger Freundeskreis noch darunter fällt, ist unsicher. Plane deshalb mit
den Pflichten auf dieser Seite, auch ohne Geld und ohne öffentliches Angebot.
Für ein öffentliches Angebot ist Famio nicht vorgesehen.

## Was der Betreiber technisch kann

Das müssen die Familien wissen, bevor sie Daten eingeben:

- Er kann Datenbank, Dateien und Sicherungen lesen, denn der Schlüssel liegt bei
  ihm.
- Er sieht im Protokoll des Systems das Audit-Log mit Namen, zum Beispiel neue
  Geräte, geänderte Rechte oder ausgelöste SOS-Alarme.
- Er kann den Server verändern, abschalten oder verlieren.

Eine Familie, die das nicht möchte, betreibt besser einen eigenen Server oder
nutzt die App mit „Ohne Server starten“ nur auf einem Gerät.

## Technische Mindestanforderungen

[Art. 32 DSGVO](https://dsgvo-gesetz.de/art-32-dsgvo/) verlangt Schutz, der zum
Risiko passt. Bei Gesundheits- und Kinderdaten gehört mindestens dazu:

- **Trennung:** je Familie ein eigener Server in einem eigenen Container oder
  einer eigenen VM, mit eigener Datenbank, eigenem Schlüssel, eigener Adresse
  und eigenen Sicherungen.
- **Eigenes Netz:** Administratoren einer Familie können Verbindungen zu anderen
  Diensten eintragen, auch zu Adressen im Netz des Servers. Ein Server für
  andere gehört deshalb in ein Netz ohne Zugang zum eigenen Heimnetz.
- **Verschlüsselte Verbindungen:** nur HTTPS anbieten, `FAMIO_REQUIRE_TLS`
  eingeschaltet lassen und in `FAMIO_TRUSTED_PROXIES` genau den eigenen Proxy
  eintragen.
- **Schlüssel getrennt aufbewahren:** `FAMIO_KEY_FILE` weder in den Datenordner
  noch zusammen mit den Daten in dieselbe Sicherung legen.
- **Aktuell halten:** Updates von Famio, Betriebssystem und Proxy zeitnah
  einspielen.
- **Sicherungen:** regelmäßig prüfen und das Zurückspielen üben.
- **Kein eigenes Konto:** Der Betreiber gibt den Einrichtungscode weiter, die
  Familie legt ihren Administrator selbst an. Für alle Erwachsenen die
  Zwei-Faktor-Anmeldung verlangen.
- **Sparsam bleiben:** nicht benötigte Bereiche unter Server-Verwaltung →
  Bereiche ausblenden, vor allem den Standort. Protokolle kurz aufbewahren.

## Pflichten

| Pflicht | Was zu tun ist |
|---|---|
| Rollen klären | Festlegen, wofür der Betreiber selbst verantwortlich ist (etwa Kontaktdaten und Protokolle) und wo er im Auftrag der Familie arbeitet. Davon hängen die übrigen Pflichten ab. |
| Rechtsgrundlage (Art. 6 und [9 DSGVO](https://dsgvo-gesetz.de/art-9-dsgvo/)) | Gesundheitsdaten brauchen eine besondere Grundlage, meist die ausdrückliche Einwilligung. Zu klären ist auch, was für Personen gilt, die selbst kein Konto haben, etwa Großeltern oder Babysitter. |
| Informieren ([Art. 13 DSGVO](https://dsgvo-gesetz.de/art-13-dsgvo/)) | Vor der Nutzung sagen: wer betreibt den Server, wie ist er erreichbar, welche Daten werden wofür wie lange gespeichert, wer bekommt sie, welche Rechte gibt es. Grundlage können die [Datenschutzinformationen](datenschutz.md) sein, ergänzt um die eigene Kontaktstelle. |
| Vertrag mit jeder Familie ([Art. 28 DSGVO](https://dsgvo-gesetz.de/art-28-dsgvo/)) | Arbeitet der Betreiber im Auftrag, ist ein schriftlicher Vertrag nötig, auch elektronisch: Zweck, Datenarten, Schutzmaßnahmen, weitere Dienstleister, Löschung am Ende. |
| Datenschutz-Folgenabschätzung ([Art. 35 DSGVO](https://dsgvo-gesetz.de/art-35-dsgvo/)) | Risiken und Schutzmaßnahmen vor dem Start schriftlich bewerten. Für Gesundheitsdaten aus mobilen Apps an zentraler Stelle nennt die deutsche [Liste der Aufsichtsbehörden](https://www.datenschutzkonferenz-online.de/media/ah/20181017_ah_DSK_DSFA_Muss-Liste_Version_1.1_Deutsch.pdf) sie unter Nr. 16, auch wenn die Verarbeitung nicht umfangreich ist. |
| Datenschutzbeauftragte Person (nur Deutschland) | Nach [§ 38 BDSG](https://www.gesetze-im-internet.de/bdsg_2018/__38.html) unabhängig von der Personenzahl nötig, sobald eine Folgenabschätzung vorgeschrieben ist. Eine Änderung ist geplant, aber noch nicht beschlossen (Stand Dezember 2026). |
| Verzeichnis führen ([Art. 30 DSGVO](https://dsgvo-gesetz.de/art-30-dsgvo/)) | Aufschreiben, welche Daten wofür verarbeitet werden. Die Ausnahme für kleine Betriebe gilt nicht bei Gesundheitsdaten. |
| Datenpannen melden ([Art. 33](https://dsgvo-gesetz.de/art-33-dsgvo/) und [34 DSGVO](https://dsgvo-gesetz.de/art-34-dsgvo/)) | Betroffene Familien unverzüglich informieren. Wer verantwortlich ist, meldet möglichst binnen 72 Stunden an die Aufsichtsbehörde und bei hohem Risiko auch den betroffenen Personen. |
| Kinder schützen ([Art. 8 DSGVO](https://dsgvo-gesetz.de/art-8-dsgvo/)) | In Deutschland entscheiden bei Kindern unter 16 Jahren die Eltern über eine Einwilligung, in anderen Ländern liegt die Grenze zwischen 13 und 16. |
| Weitere Empfänger nennen | Karten, Wetter, Mitteilungsdienste, verbundene Kalender und Listen erhalten je nach Nutzung Daten. Welche das sind, steht in den [Datenschutzinformationen](datenschutz.md). Auch ein gemieteter Server gehört dazu. |
| Löschen | Am Ende alle Daten, Schlüssel und Sicherungen löschen. Famio bewahrt Sicherungen etwa fünf Wochen auf, eigene Kopien des Containers oder der VM kommen dazu. |

## Rechte der Familien und ihrer Mitglieder

Diese Rechte hat jede Person einzeln, auch gegenüber den Administratoren der
eigenen Familie:

- **Auskunft und Mitnahme:** Eigene Daten lädt jedes Mitglied selbst unter
  Einstellungen → „Meine Daten exportieren“. Administratoren können die Daten der
  ganzen Familie exportieren. Zieht die Familie auf einen eigenen Server um,
  übergibt der Betreiber Datenordner und Schlüssel
  ([Anleitung](../deploy/lxc/README.md)) und löscht danach seine Kopien.
- **Berichtigung und Löschung:** Einträge ändern und löschen die Mitglieder in
  der App, ebenso das eigene Konto. Kinderkonten löscht ein Administrator der
  Familie. Was in der App nicht geht, muss der Betreiber erledigen.
- **Einschränkung, Widerspruch und Widerruf:** Eine Einwilligung lässt sich
  jederzeit zurücknehmen, etwa für den Standort.
- **Beschwerde:** Jede Person kann sich an eine Datenschutz-Aufsichtsbehörde
  wenden ([Art. 77 DSGVO](https://dsgvo-gesetz.de/art-77-dsgvo/)).

## Rechte des Betreibers

- Er entscheidet, wen er aufnimmt, und darf Speicherplatz, Mitgliederzahl und
  Bereiche begrenzen.
- Er darf den Betrieb beenden, mit einer vorher vereinbarten Frist, in der die
  Familie ihre Daten mitnehmen kann.
- Er darf einen Server vorübergehend sperren, wenn er missbraucht wird oder
  andere gefährdet.
- Er darf **nicht** ohne Auftrag in Daten der Familien sehen, sie für eigene
  Zwecke nutzen oder weitergeben, auch nicht zur Fehlersuche. Hilfe geht mit
  einem Blick auf den Bildschirm der Familie.

## Notfallknopf, Standort und Gesundheit

Der SOS-Alarm hängt am Server und an dessen Internetverbindung. Er ersetzt keinen
Notruf 112. Fällt der Server aus, erreicht der Alarm die Familie nicht. Das
gehört vorab besprochen, sonst bleibt die Funktion besser unbenutzt.
Gesundheitshinweise in Famio dienen der Orientierung und ersetzen keinen
ärztlichen Rat.

## Vor der ersten fremden Familie

- [ ] Rollen geklärt und, wo nötig, rechtlich beraten lassen
- [ ] Folgenabschätzung geschrieben, Verzeichnis angelegt
- [ ] Vereinbarung geschlossen: Zweck, Schutz, Verfügbarkeit, Kosten, Frist zum
  Beenden, Löschung
- [ ] Familie informiert, dass der Betreiber technisch mitlesen kann
- [ ] Eigener Server, eigener Schlüssel, eigenes Netz, nur HTTPS
- [ ] Sicherung zurückgespielt und Ablauf für Datenpannen festgelegt
- [ ] Vertretung benannt, falls der Betreiber ausfällt

## Lizenz und Haftung

Famio steht unter der [PolyForm Strict License 1.0.0](../LICENSE). Sie erlaubt
die nichtkommerzielle Nutzung, aber kein Ändern oder Weitergeben. Wer Geld für
den Betrieb nehmen möchte, braucht vorher eine schriftliche Genehmigung. Die
Software kommt ohne Gewähr. Das Famio-Projekt ist an Vereinbarungen zwischen
Betreibern und Familien nicht beteiligt, hat keinen Zugriff auf deren Server und
haftet nicht für deren Betrieb, soweit das Gesetz das zulässt.
