<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <strong>Deutsch</strong> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-de.jpg" width="1080" alt="Token Lens · Wofür haben Sie diesen Monat Tokens verbraucht?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Für Mac laden</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ Trailer laden · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.de.md">Anleitung</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">Neuerungen</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# Wofür haben Sie diesen Monat Tokens verbraucht?

Token Lens liest die Nutzungsdaten, die Ihre KI-Werkzeuge auf dem Mac speichern. Vergleichen Sie **Codex, Claude, Antigravity und DeepSeek**. Wählen Sie einen Tag mit hohem Verbrauch und verfolgen Sie die Spitze über Projekt und Sitzung bis zur einzelnen Anfrage.

<p align="center">
  <a href="#start">Installation</a> &nbsp; · &nbsp; <a href="#flow">Nutzung &amp; Kosten</a> &nbsp; · &nbsp; <a href="#live">Kontingent</a> &nbsp; · &nbsp; <a href="#turns">Sitzungen</a> &nbsp; · &nbsp; <a href="#work">Agenten</a> &nbsp; · &nbsp; <a href="#projects">Projekte</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">Clients</a> &nbsp; · &nbsp; <a href="#help">Fragen</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-de-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-de-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="Dashboard von Token Lens mit zwei Kontingenten, kumuliertem Verbrauch und Cache-Anteilen" width="992"></picture></a>
  <br><sub>Native macOS-Oberfläche · Alle Bilder und Videos zeigen Beispieldaten · Die zusätzlichen Demos zeigen die englische Oberfläche</sub>
</p>

<details>
<summary>Dashboard im Detail anzeigen</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-de-dark.png">
    <img src="./docs/images/0.25/dashboard-de-light.png" width="1080" alt="Dashboard von Token Lens mit zwei Kontingenten, kumuliertem Verbrauch und Cache-Anteilen">
  </picture>
</p>

</details>

### Auf dem Mac in Aktion · Englisch

[**01:00** · Trailer laden](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Rundgang](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Ausführliche Anleitung](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Kapitel**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

<a id="flow"></a>

## 61,3 % der Token, aber nur 6,4 % der Kosten?

Im Beispielmonat stammen **36,4 von 59,3 Millionen Token** aus dem Cache. Zu den API-Preisen der Modelle entfallen darauf **6,77 USD** von geschätzt **105,11 USD** insgesamt. Diese Modelle berechnen für das Lesen aus dem Cache weniger als für neue Eingaben.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="Cache-Lesezugriffe aus acht Projekten für dieselben 560 Einträge nach Token und geschätzten API-Kosten" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">Anteil an den Token · 61,3 %</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">Kostenanteil · 6,4 %</a></sub>
</p>

Öffnen Sie den **Nutzungsfluss** (⌘9). Folgen Sie einem Band vom Projekt zum Modell, wählen Sie rechts **Lesezugriff** und wechseln Sie zu **API-Gegenwert**. Unten sehen Sie den Anteil der Auswahl am Gesamtwert. Die Prozentzahlen in der Grafik zeigen die Verteilung innerhalb der Auswahl.

Öffnen Sie die **Anfrageliste** (⌘2). Filtern Sie nach Projekt oder Modell und klappen Sie eine Antwort auf, um neue Eingaben, Cache-Lesezugriffe und Ausgaben zu vergleichen. Sie können gezielt die gefilterten Zeilen als CSV exportieren.

<details>
<summary>Was würde dieselbe Nutzung mit einem anderen Modell kosten?</summary>

Markieren Sie unter **Sitzung** eine Zeile und wählen Sie **Modellkosten vergleichen**. Im folgenden Beispiel kosten dieselben 160 Anfragen je nach Tarif **41,89 USD** oder **4,61 USD**. Nur die Stückpreise ändern sich. Die Simulation sendet keine Prompts erneut und erlaubt keine Aussage zur Antwortqualität.

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="Was würde dieselbe Nutzung mit einem anderen Modell kosten?"></a>
</p>

</details>

<a id="live"></a>

## Alles im Blick, direkt über dem Editor

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="Die Kapsel auf einem Display ohne Aussparung öffnet sich, wechselt von ChatGPT zu Antigravity und schließt sich wieder" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="Gemeldete Kontingentwerte und Rücksetzungen über der lokalen Projektaktivität"></a>
</p>

<p><strong>Reicht mein Kontingent bis zum nächsten Zurücksetzen?</strong><br>Bewegen Sie den Zeiger zur Aussparung oder zur Kapsel am oberen Bildschirmrand. Klicken Sie auf einen Anbieter, um Restkontingent und Zeitpunkt der nächsten Rücksetzung zu sehen. Liegen genügend Messwerte vor, erscheint auch eine Prognose.</p>

<p><strong>Braucht der Agent eine Antwort?</strong><br>Das HUD unterscheidet Antworten, Rückfragen und Freigabeanfragen. Rückfragen und Freigabeanfragen bleiben standardmäßig sichtbar.</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="Unter der Aussparung erscheint eine neue Antwort und zieht sich beim Schließen zurück" width="520"></picture></a><br><sub>Der Ring um das × zeigt die Restzeit. Wenn Sie den Hinweis schließen, bleibt die Freigabe offen.</sub>
</p>

### Nur diesen Durchlauf messen

Starten Sie vor einem Refactoring **Boost** und wählen Sie das Projekt. Die übrigen Sitzungen können weiterlaufen. Der Zähler startet bei null, die Kurve zeigt die letzte Minute und die Übersicht behält die Tagessumme. Beim Beenden von Boost bleibt der Verlauf erhalten.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="Boost zeigt neu hinzugekommene Token und die letzte Anfrage über dem Fünf-Stunden- und dem Wochenkontingent"></a>
</p>

<details>
<summary>Kurzfristige Ausschläge, langfristiger Trend und zurückgesetzte Kontingente</summary>

Eine Serie von Anfragen kann die kurzfristigen Balken anheben, obwohl der längerfristige Verlauf stabil bleibt. Klicken Sie auf die Balken, um beide Zeiträume zu sehen. Ihre Länge hängt von der jüngsten Aktivität ab.

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="Für den kurzen Zeitraum laufen noch Messungen, für den langen ist bereits ein Trend sichtbar"></a>
</p>

Die Balken zählen lokale Token. Die Prognose passt sich den Messwerten des Kontos an. Jedes Codex-Konto behält seinen eigenen Kontingentverlauf. Dort sehen Sie, welche Projekte vor und nach einer Rücksetzung aktiv waren.

</details>

<a id="turns"></a>

## Was kam in Runde 47 hinzu?

Die markierte Runde verbrauchte **12.700 neue Token** und las rund **7.820** aus dem Cache. Oben sehen Sie den Zuwachs pro Runde, unten die Belegung des Kontextfensters. Gestrichelte Linien markieren vom Client aufgezeichnete Kontextkomprimierungen.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="Runde 47 mit Detailwerten über dem Kontextverlauf mit 272.000 Token als Obergrenze und markierten Komprimierungen"></a>
</p>

Öffnen Sie **Sitzung → Verlauf** und klicken Sie auf einen Balken. Vergleichen Sie neue Eingaben, Reasoning, Ausgaben und Cache-Lesezugriffe mit der Kontextkurve darunter. Fehlen im Protokoll die Runden-IDs, zeigt die Ansicht einzelne Anfragen. Unter **Ausführung** sehen Sie Werkzeugaufrufe und Modellantworten auf derselben Zeitachse.

<details>
<summary><strong>Beispiel für einen Sitzungsverlauf anzeigen</strong></summary>

![Beispiel für einen Sitzungsverlauf anzeigen](./docs/images/0.25/sessions-en.png)

Sitzungen zu gruppieren und vollständige Gespräche zu speichern sind getrennte Funktionen. Die lokale verschlüsselte Speicherung ist optional. Über einen weiteren Schalter lassen sich auch die Ein- und Ausgaben der Werkzeuge sichern.

</details>

<a id="work"></a>

## Welcher Agent wartet auf eine Antwort?

Öffnen Sie **Agenten** (⇧⌘A). Hier warten zwei von drei Sitzungen auf eine Eingabe. Wählen Sie eine Sitzung, um die Aufgabe zu prüfen, zum ursprünglichen Client zurückzukehren oder eine Nachricht für eine unterstützte lokale CLI zu entwerfen.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio und Orbit Notes warten auf Eingaben, während Gallery weiterarbeitet"></a>
</p>

### Wo sind die zweieinhalb Minuten geblieben?

Unter **Ausführung** (⇧⌘E) sehen Sie das erste Token nach **4,6 Sekunden**. Von insgesamt **2 Min. 30 Sek.** waren **2 Min. 2 Sek.** mit Werkzeugaktivität belegt. Mehrere Balken überlappen sich. Wer ihre Länge addiert, zählt dieselben Sekunden mehrfach. **28 Sekunden** bleiben ohne Zuordnung.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="Parallele Befehle, Konnektor, Suche und Unteragent auf derselben Zeitachse"></a>
</p>

<a id="projects"></a>

## Vom geschäftigsten Tag zur Monatskarte

Fixieren Sie unter **Trends** (⌘3) einen Tag, vergleichen Sie zwei Zeiträume und gliedern Sie die Kostendifferenz nach Projekt oder Modell. Im Wasserfalldiagramm erkennen Sie, welche Änderungen einander ausgleichen. Unter **Modell** (⌘4) können Sie Tempo, Latenz und Denkaufwand vergleichen, sofern der Client sie erfasst.

Die **Monatskarte** zeigt hier acht Projekte. Die Größe eines Kreises steht für die Tokenzahl, die Farbe für das meistgenutzte Modell. Eine Linie verbindet Projekte, die am selben Tag aktiv waren. Unter **Projekt** (⌘5) können Sie die Sitzungen und Meilensteine jedes Projekts nachverfolgen.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="Monatskarte mit acht Projekten und Verbindungen an gemeinsamen Arbeitstagen"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="Wochenbericht mit 204 Anfragen, ausgeblendeten Namen, Sitzungstiteln und Beträgen"></a>
</p>

Wählen Sie vor dem Teilen des **Wochenberichts**, ob Projektnamen, Sitzungstitel und Beträge sichtbar sein sollen. Prüfen Sie die Vorschau vor dem Speichern als PNG. Kontrollieren Sie bei CSV-Dateien auch mit Aliasnamen die Zeitangaben, Modelle und Kosten.

<details>
<summary>Einen Arbeitstag nach Projekten abspielen</summary>

Unter **Aktive Zeiten** (⌘7) können Sie die Heatmap zwischen Token, Anfragen und Kosten umschalten. Spielen Sie einen Tag ab. Jedes Projekt hat seine eigene Spur, Zeiten ohne Aktivität werden übersprungen.

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="Einen Arbeitstag nach Projekten abspielen"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass, das Desktop-HUD und Ling

Wenn Sie das Fenster verschieben, scheinen die Farben des Hintergrundbilds durch die Seitenleiste. Unter **Optionen → Erscheinungsbild** passen Sie Transparenz und Hintergrundraster an. Für das HUD können Sie Material, Beleuchtung bei Arbeit und im Leerlauf sowie die Anzeigedauer von Hinweisen festlegen.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="Ein natives Fenster mit Liquid Glass bewegt sich über den Mac-Schreibtisch" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="Ling springt am Ende des Trailers in den Signalring" width="411"></picture></a><br><sub>Im Trailer sehen Sie Liquid Glass auf dem Mac ab 00:15 und Lings Sprung ab 00:55</sub>
</p>

Holen Sie **Ling** aus der Seitenleiste auf den Schreibtisch. Starten Sie einen Fokustimer, prüfen Sie die heutige Nutzung oder geben Sie ihr einen Snack. Ein Herz kennzeichnet ihre Favoriten.

<details>
<summary>Lings 25-Minuten-Timer und die heutige Nutzung nach Modell ansehen</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="Lings 25-Minuten-Timer und die heutige Nutzung nach Modell ansehen"></a>
</p>

</details>

<a id="start"></a>

## In drei Schritten loslegen

1. Laden Sie die ZIP-Datei herunter, entpacken Sie sie und verschieben Sie **Token Lens.app** in den Ordner „Programme“. Die App ist lokal signiert und wurde von Apple nicht notarisiert. Ist sie bereits installiert, wählen Sie **Nach Updates suchen**.
2. Prüfen Sie unter **Datenquellen**, ob die Nutzungsdaten im Ordner Ihres Clients lesbar sind. Für die lokale Zählung ist kein API-Schlüssel erforderlich.
3. Wählen Sie einen Anbieter und einen Zeitraum. Mit **⌘2** öffnen Sie die Anfragen. Sie können die Systemsprache übernehmen oder in den allgemeinen Einstellungen eine von acht Sprachen wählen.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Anleitung](./docs/guide.de.md)

<a id="clients"></a>

## Unterstützte Clients

| Unterstützte Clients | Verfügbare Daten |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Aktive und archivierte Codex-Sitzungen, Kontingentverlauf pro Konto und gemeinsame Limits, sofern gemeldet. Lokale Codex-Daten allein reichen nicht aus, um die Nutzung des Webchats zu messen. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Nutzung von Claude Code und Cowork, gemeldete Limits und optionale Synchronisierung von Chats auf claude.ai. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Schritte mit Verbrauchsdaten in der Desktop-App, der IDE und der CLI. Eine kompatible CLI mit angemeldetem Konto kann Kontingente pro Modell liefern. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness-Sitzungen und erkennbare DeepSeek-Anfragen. Zur Abfrage des Guthabens ist ein API-Schlüssel erforderlich. |

**≈** kennzeichnet Schätzungen. Der API-Vergleichswert berücksichtigt bekannte Preise. Tokens werden auch ohne Preisangabe gezählt. Maßgeblich ist die Rechnung des Anbieters.

Antigravity gruppiert nach Client und kann Modelle mehrerer Anbieter enthalten. Dadurch überschneiden sich manche Ansichten. Wer alle vier Summen addiert, kann dieselbe Anfrage doppelt zählen.

<a id="help"></a>

## Häufige Fragen

<details>
<summary>Dateien wurden gefunden. Warum bleibt die Übersicht leer?</summary>

Prüfen Sie den Dienst und den Zeitraum. Suchen Sie unter **Datenquellen** (⌘8) nach aktuellen Einträgen mit Nutzungsdaten. Komprimierte Codex-Protokolle benötigen **zstd**. Sobald der Client die Daten geschrieben hat, aktualisieren Sie mit **⌘R**.

</details>

<details>
<summary>Ich sehe Token. Warum steht beim Kontingent nur ein Strich?</summary>

Der lokale Verlauf kann bereits Nutzungsdaten enthalten, während der Dienst noch kein Kontingent gemeldet hat. Prüfen Sie das aktive Konto und den letzten Messzeitpunkt. Ein Strich bedeutet, dass der Messwert fehlt. Es kann noch Kontingent verfügbar sein.

</details>

<details>
<summary>Wo finde ich den Preis für ein neues Modell?</summary>

Suchen Sie unter **Optionen → Preise** nach der genauen Modell-ID und prüfen Sie die lokalen Regeln. Token ohne bekannten Preis erscheinen in den Diagrammen. Die Kostensumme enthält nur berechenbare Beträge.

</details>

## Welche Daten auf dem Mac bleiben

Der Nutzungsindex bleibt lokal. Die automatische Abfrage des Codex-Kontingents und die Aktualisierung der Wechselkurse sind standardmäßig aktiv. Konto- und Preisabfragen, die optionale Synchronisierung und Updates verwenden das Netzwerk. Prüfen Sie Exporte vor der Weitergabe und blenden Sie Projektnamen aus. Veröffentlichen Sie in Issues keine Zugangsdaten, Rohprotokolle oder Gespräche.

[Liquid Glass · HUD · Ling](./docs/guide.de.md#desktop)

---

**[Token Lens unterstützen](./SUPPORT.md)** &nbsp; · &nbsp; [Fehler melden oder Funktion vorschlagen](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Sicherheitsproblem vertraulich melden](./SECURITY.md) &nbsp; · &nbsp; [Lizenz](./LICENSE)

Offizielle Versionen sind für den privaten, nicht kommerziellen Gebrauch kostenlos. Der Quellcode steht zur Einsicht bereit. Änderungen, Weitergabe und kommerzielle Nutzung erfordern eine vorherige schriftliche Erlaubnis. Für Code Dritter gelten die jeweiligen Lizenzen. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
