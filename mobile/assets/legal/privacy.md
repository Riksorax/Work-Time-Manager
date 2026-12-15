# Datenschutzerklärung
Stand: Dezember 2026

## 1. Einleitung
Wir nehmen den Schutz Ihrer persönlichen Daten ernst. Diese Datenschutzerklärung informiert Sie gemäß Art. 13 DSGVO über die Verarbeitung personenbezogener Daten bei der Nutzung der Work Time Manager App für Android.

## 2. Verantwortlicher
Verantwortlich für die Datenverarbeitung ist:

Speulmans, Frank Web & App Entwicklung am Niederrhein \
Frank Speulmans \
Thielenstr. 3 \
47574 Goch \
Deutschland \
Telefon: 015256818526 \
E-Mail: Franksp20.fs@gmail.com

## 3. Welche Daten werden erhoben?
Je nach Nutzung der App werden folgende Daten verarbeitet:

* **Arbeitszeitdaten:** Datum, Arbeitsbeginn, Arbeitsende, Pausen, Eintragstyp, Home-Office-Kennzeichen, selbst eingegebene Arbeitsorte, Arbeitszeit-Profile und Wochen-Reflexionen (auch ohne Anmeldung, dann nur lokal)
* **Überstundensaldo und Einstellungen:** Soll-Arbeitszeit, Arbeitstage, Gleitzeitgrenzen, Erinnerungen (auch ohne Anmeldung, dann nur lokal)
* **Kontodaten (nur bei Anmeldung mit Google):** Name, E-Mail-Adresse, Profilbild-URL, Google-Nutzer-ID
* **Premium-Status und Kaufdaten (nur bei einem Kauf):** Kunden-ID bei RevenueCat, gekauftes Produkt, Abo-Status, Kaufzeitpunkt und Kaufbeleg von Google Play
* **Absturzberichte:** Fehlermeldung und Programmstelle, Gerätemodell, Android- und App-Version, Zeitpunkt sowie eine zufällige Installations-ID
* **Technische Daten bei jeder Verbindung zu unseren Servern:** IP-Adresse, Zeitpunkt, aufgerufene Schnittstelle, App-Version

Zahlungsdaten (z. B. Kartennummer) erhalten wir nicht; die Zahlung wickelt ausschließlich Google Play ab. Die App erhebt keine GPS-Standortdaten und keine besonderen Kategorien personenbezogener Daten (Art. 9 DSGVO).

## 4. Zwecke und Rechtsgrundlagen
* Erfassung, Speicherung und Auswertung Ihrer Arbeitszeiten, Berechnung von Überstunden und Berichten, Synchronisation über mehrere Geräte und Anmeldung: Erfüllung des Nutzungsvertrags (Art. 6 Abs. 1 lit. b DSGVO)
* Kauf und Verwaltung von Premium: Erfüllung des Kaufvertrags (Art. 6 Abs. 1 lit. b DSGVO) sowie gesetzliche Aufbewahrungspflichten (Art. 6 Abs. 1 lit. c DSGVO)
* Absturzberichte, Schutz der Schnittstellen vor Missbrauch (App Check), Auslieferung über Cloudflare: berechtigtes Interesse an einer stabilen und sicheren App (Art. 6 Abs. 1 lit. f DSGVO)
* Lokale Speicherung auf Ihrem Gerät: für den von Ihnen gewünschten Dienst unbedingt erforderlich (§ 25 Abs. 2 Nr. 2 TDDDG)

## 5. Speicherung der Daten
**Lokale Speicherung (ohne Anmeldung):** Alle Daten werden ausschließlich auf Ihrem Gerät gespeichert. Sie verbleiben dort, bis Sie sie in der App löschen, die App-Daten löschen oder die App deinstallieren. Erinnerungen und das Startbildschirm-Widget arbeiten ebenfalls nur lokal. Die PIN der App-Sperre liegt verschlüsselt im sicheren Speicher des Geräts.

**Android-Sicherung:** Haben Sie die automatische Sicherung von Android aktiviert, sichert Android die lokalen App-Daten (außer der App-Sperre) in Ihr Google-Konto. Das steuern Sie in den Android-Einstellungen; wir haben darauf keinen Zugriff.

**Cloud-Speicherung (bei Anmeldung):** Ihre Daten werden über unsere eigene Programmierschnittstelle (API) in Google Firebase Firestore gespeichert; Berichte und Auswertungen berechnet unser Server. Die Übertragung erfolgt verschlüsselt. Die Daten bleiben gespeichert, solange Ihr Konto besteht.

**Absturzberichte** werden von Firebase Crashlytics 90 Tage gespeichert.

## 6. Eingesetzte Dienstleister

**Google Firebase (Authentication, Firestore, Crashlytics, App Check):** Anbieter ist die Google Ireland Limited, Gordon House, Barrow Street, Dublin 4, Irland (Muttergesellschaft Google LLC, USA). Firebase Authentication verwaltet die Anmeldung mit Google, Firestore speichert Ihre Daten bei Anmeldung, Crashlytics übermittelt bei einem Absturz einen Absturzbericht, und App Check prüft über die Google Play Integrity API, dass Anfragen von einer unveränderten App stammen. Mit Google besteht ein Auftragsverarbeitungsvertrag (Google Cloud Data Processing Addendum). Weitere Informationen: https://firebase.google.com/support/privacy

**Hosting (Hetzner):** Unsere API läuft auf Servern der Hetzner Online GmbH, Industriestr. 25, 91710 Gunzenhausen, in Deutschland. Mit Hetzner besteht ein Vertrag zur Auftragsverarbeitung nach Art. 28 DSGVO.

**Cloudflare:** Die Verbindungen zu unserer API laufen über das Netzwerk der Cloudflare, Inc., 101 Townsend St., San Francisco, CA 94107, USA. Cloudflare arbeitet als Reverse-Proxy und wehrt Angriffe ab; dabei verarbeitet Cloudflare die technischen Verbindungsdaten, insbesondere Ihre IP-Adresse. Mit Cloudflare besteht ein Vertrag zur Auftragsverarbeitung. Weitere Informationen: https://www.cloudflare.com/de-de/privacypolicy/

**Käufe (RevenueCat und Google Play):** Den Kauf von Premium wickelt Google Play ab (Google Ireland Limited); es gelten dort die Datenschutzbestimmungen von Google. Zur Verwaltung von Käufen und Abos nutzen wir RevenueCat (RevenueCat, Inc., USA). RevenueCat erhält dazu eine Kunden-ID, den Kaufbeleg von Google Play, das gekaufte Produkt und den Abo-Status. Weitere Informationen: https://www.revenuecat.com/privacy/

**Sprachbefehle (Google Assistant):** Nutzen Sie Sprachbefehle wie „Hey Google, öffne Arbeitstag starten in Work Time Manager“, verarbeitet Google die Spracheingabe nach den Datenschutzbestimmungen von Google. Die App erhält nur den erkannten Befehl.

**Bewertung im Play Store:** Bitten wir Sie in der App um eine Bewertung, läuft diese vollständig über Google Play; wir erhalten dabei keine personenbezogenen Daten.

## 7. Übermittlung in Drittländer
Google, Cloudflare und RevenueCat haben ihren Sitz (bzw. ihre Muttergesellschaft) in den USA. Eine Übermittlung dorthin ist möglich. Sie erfolgt auf Grundlage des EU-US Data Privacy Framework (Angemessenheitsbeschluss der EU-Kommission, Art. 45 DSGVO) bzw. von EU-Standardvertragsklauseln (Art. 46 Abs. 2 lit. c DSGVO).

## 8. Weitergabe von Daten
Ihre Daten werden nicht verkauft, vermietet oder für Werbung genutzt. Eine Weitergabe erfolgt nur:
* an die in Abschnitt 6 genannten Dienstleister im beschriebenen Umfang
* bei gesetzlicher Verpflichtung
* mit Ihrer ausdrücklichen Einwilligung

## 9. Ihre Rechte
Sie haben das Recht auf:
* Auskunft über Ihre gespeicherten Daten (Art. 15 DSGVO)
* Berichtigung unrichtiger Daten (Art. 16 DSGVO)
* Löschung Ihrer Daten (Art. 17 DSGVO)
* Einschränkung der Verarbeitung (Art. 18 DSGVO)
* Datenübertragbarkeit (Art. 20 DSGVO)
* Widerspruch gegen die Verarbeitung auf Grundlage berechtigter Interessen (Art. 21 DSGVO)

Zur Ausübung Ihrer Rechte genügt eine E-Mail an Franksp20.fs@gmail.com.

## 10. Beschwerderecht bei der Aufsichtsbehörde
Sie haben das Recht, sich bei einer Datenschutz-Aufsichtsbehörde zu beschweren (Art. 77 DSGVO). Zuständig ist:

Landesbeauftragte für Datenschutz und Informationsfreiheit Nordrhein-Westfalen \
Postfach 20 04 44 \
40102 Düsseldorf \
Telefon: +49 211 38424-0 \
E-Mail: poststelle@ldi.nrw.de \
Web: https://www.ldi.nrw.de

## 11. Account-Löschung
Sie können Ihren Account und alle zugehörigen Daten jederzeit in den Einstellungen der App unwiderruflich löschen. Die Löschung der Daten in Firebase erfolgt innerhalb von 30 Tagen. Ein laufendes Abo kündigen Sie bitte zusätzlich in Google Play.

## 12. Änderungen der Datenschutzerklärung
Wir passen diese Datenschutzerklärung an, wenn sich die Rechtslage oder die App ändert. Es gilt die jeweils in der App angezeigte Fassung.

## 13. Kontakt
Bei Fragen zum Datenschutz erreichen Sie uns unter Franksp20.fs@gmail.com.

[Impressum](imprint.html)
