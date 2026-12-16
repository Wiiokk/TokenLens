[← Token Lens](../README.en.md) · [简体中文](guide.zh-CN.md) · [English](guide.en.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · [Français](guide.fr.md) · **Deutsch** · [Português (Brasil)](guide.pt-BR.md)

# Token Lens im Überblick

## Installieren und Sprache wählen

Sie benötigen einen Mac mit Apple-Chip und macOS 26 oder neuer. Laden Sie auf der [Seite der aktuellen Version](https://github.com/Wiiokk/TokenLens/releases/latest) die Datei mit der Endung `macOS-arm64.zip` herunter. Prüfen Sie die Quelle. Die App ist lokal signiert und wurde von Apple nicht notarisiert. Entpacken Sie das Archiv und verschieben Sie `Token Lens.app` in den Ordner „Programme“.

Ab Build 66 stehen acht Sprachen zur Verfügung. Wählen Sie in den allgemeinen Einstellungen **Deutsch** oder die Systemsprache und starten Sie die App neu.

## Datenquellen einrichten

Aktivieren Sie die gewünschten Programme in den Einstellungen unter **Datenquellen**. Prüfen Sie dort die Verzeichnisse und in der Seitenleiste die gefundenen Dateien. Für komprimierte Protokolle benötigen Sie `zstd`.

| Dienst | Datenquellen |
| --- | --- |
| ChatGPT / Codex | Sitzungen und Archive unter `~/.codex` oder `$CODEX_HOME`. Die lokalen Nutzungsdaten stammen aus Codex. |
| Claude | Claude-Code-Protokolle und Cowork-Aufgaben. Verbinden Sie claude.ai, um Kontingente abzurufen. Die optionale Chatsynchronisierung ist standardmäßig ausgeschaltet. |
| Antigravity | Protokolle unter `~/.gemini`. Bei Verwendung des Standardordners liefert die CLI ab Version 1.5.22 die Modellkontingente, sofern Sie bei Google angemeldet sind. |
| DeepSeek | Harness-Sitzungen unter `~/.dsh/sessions` oder `$DSH_HOME/sessions`. Nur die Guthabenabfrage erfordert einen API-Schlüssel. Er bleibt im macOS-Schlüsselbund. |

## Zwischen Konten wechseln

Wechseln Sie das Konto in Codex. Bei automatischer Prüfung blendet Token Lens den alten Messwert aus, bis die Prüfung abgeschlossen ist. Falls sie fehlschlägt, aktualisieren Sie die Ansicht. Klicken Sie neben dem Kontingent auf den Kontonamen, um letzte Messwerte und Rücksetzzeiten zu vergleichen. Über den Stift können Sie lokal einen Namen und eine Farbe vergeben.

Ein ausdrücklich gemeldetes gemeinsames Kontingent erscheint einmal. Falls nur Codex erscheint und ChatGPT die gemeinsame Nutzung bestätigt, aktivieren Sie diese im jeweiligen Kontoprofil. Getrennt gemeldete Kontingente bleiben getrennt.

**≈** kennzeichnet eine lokale Schätzung. Bei einem unerklärlich hohen Verbrauch zeigt Token Lens den Messwert an und lässt das Intervall bei der Kalibrierung aus. Mit neuen verlässlichen Daten setzt die Prognose wieder ein. Ob der Mehrverbrauch durch Chats oder andere Geräte entstand, bleibt offen.

## Tastenkürzel

| Tasten | Funktion |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Übersicht, Anfragen, Trends |
| ⌘0 / ⌘⇧E | Nutzungsfluss, Ausführungsanalyse |
| ⌘⇧M / ⌘R | Menüleistenfenster umschalten, Daten aktualisieren |
| ← / → / Esc | Fixierte Diagrammwerte durchgehen, Fixierung lösen |

## Datenschutz und Updates

Das Nutzungsprotokoll bleibt auf diesem Mac. Prüfen Sie vor der Weitergabe von Exporten Namen, Titel und Beträge. Die geschätzten API-Kosten sind unabhängig vom Abopreis.

Suchen Sie im Menü von Token Lens nach Updates. Warten Sie nach dem Download, bis Paket und Signatur geprüft sind. Schlägt die Prüfung fehl, laden Sie das Paket erneut von der offiziellen Versionsseite herunter.
