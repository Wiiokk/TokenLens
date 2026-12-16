<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <strong>Deutsch</strong> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Behalten Sie auf dem Mac Ihre KI-Nutzung, verbleibende Kontingente und die Kosten nach API-Tarif im Blick.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Für Mac laden</strong></a> · <a href="./docs/guide.de.md">Benutzerhandbuch</a> · <a href="./CHANGELOG.md">Änderungen</a> · <a href="./SUPPORT.md">Projekt unterstützen</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <strong>Download</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>Entwicklungsstand</strong> <a href="./CHANGELOG.md">main (66)</a> 8 Sprachen · Mehrere Konten und geteilte Kontingente
</p>

## Verbrauch in der Menüleiste

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-de-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-de-dark.png">
    <img src="./docs/images/menu-de-light.png" width="320" alt="Token Lens · Menüleiste · Beispieldaten">
  </picture></a>
  <br><sub>Menüleiste · Beispieldaten</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>Restkontingent auf einen Blick</strong><br>Die Menüleiste zeigt den aktuellen Verbrauch und wie schnell Ihr Kontingent sinkt. Sobald genügend Daten vorliegen, sehen Sie auch, wann es voraussichtlich aufgebraucht ist.</p>
  <p><strong>Jede Anfrage nachvollziehen</strong><br>Prüfen Sie pro Projekt, welches Modell zum Einsatz kam, wie viele Tokens aus dem Cache gelesen oder hineingeschrieben wurden und wie viele auf die Ausgabe entfielen. Vergleichen Sie die Kosten mit einem anderen Modell.</p>
  <p><strong>Konten und Kontingente unterscheiden</strong><br>Seit Build 66 erkennt Token Lens einzelne Codex-Konten und lässt Sie geteilte Kontingente kennzeichnen. Kurznamen und Farben werden nur auf Ihrem Mac gespeichert.</p>
</td>
</tr>
</table>

[↗ Dashboard auf Englisch](./docs/images/overview-en.png)

## Erste Schritte

Sie benötigen einen Mac mit Apple-Chip und macOS 26 oder neuer. Laden Sie auf der [Seite der aktuellen Version](https://github.com/Wiiokk/TokenLens/releases/latest) die Datei mit der Endung `macOS-arm64.zip` herunter. Prüfen Sie die Quelle. Die App ist lokal signiert und wurde von Apple nicht notarisiert. Entpacken Sie das Archiv und verschieben Sie `Token Lens.app` in den Ordner „Programme“.

Zum Lesen lokaler Protokolle ist kein API-Schlüssel erforderlich. Die automatische Prüfung des Codex-Kontingents und die Aktualisierung der Wechselkurse sind standardmäßig aktiv. Beides lässt sich in den Einstellungen deaktivieren. Das Zeichen ≈ kennzeichnet Schätzwerte. Den tatsächlichen Betrag finden Sie auf Ihrer Rechnung.

[**Benutzerhandbuch →**](./docs/guide.de.md)

## Unterstützte Clients

Aktivieren Sie die gewünschten Programme in den Einstellungen unter **Datenquellen**. Prüfen Sie dort die Verzeichnisse und in der Seitenleiste die gefundenen Dateien. Für komprimierte Protokolle benötigen Sie `zstd`.

| Dienst | Datenquellen |
| --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Sitzungen und Archive unter `~/.codex` oder `$CODEX_HOME`. Die lokalen Nutzungsdaten stammen aus Codex. |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Claude-Code-Protokolle und Cowork-Aufgaben. Verbinden Sie claude.ai, um Kontingente abzurufen. Die optionale Chatsynchronisierung ist standardmäßig ausgeschaltet. |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Antigravity** | Protokolle unter `~/.gemini`. Bei Verwendung des Standardordners liefert die CLI ab Version 1.5.22 die Modellkontingente, sofern Sie bei Google angemeldet sind. |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | Harness-Sitzungen unter `~/.dsh/sessions` oder `$DSH_HOME/sessions`. Nur die Guthabenabfrage erfordert einen API-Schlüssel. Er bleibt im macOS-Schlüsselbund. |

---

[Problem melden](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [Funktion vorschlagen](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [Sicherheitsproblem vertraulich melden](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [Lizenzbedingungen](./LICENSE)
