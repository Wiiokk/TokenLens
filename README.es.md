<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <strong>Español</strong> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Consulta en tu Mac el uso de la IA, la cuota disponible y el coste equivalente según las tarifas de la API.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Descargar para Mac</strong></a> · <a href="./docs/guide.es.md">Guía de uso</a> · <a href="./CHANGELOG.md">Historial de cambios</a> · <a href="./SUPPORT.md">Apoyar el proyecto</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <strong>Descarga</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>Código en desarrollo</strong> <a href="./CHANGELOG.md">main (66)</a> 8 idiomas · Varias cuentas y cuotas compartidas
</p>

## El consumo de un vistazo

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-es-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-es-dark.png">
    <img src="./docs/images/menu-es-light.png" width="320" alt="Token Lens · Barra de menús · Datos de ejemplo">
  </picture></a>
  <br><sub>Barra de menús · Datos de ejemplo</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>Tu cuota disponible de un vistazo</strong><br>La barra de menús muestra el uso reciente y el ritmo al que consumes tu cuota. Cuando hay datos suficientes, también indica cuándo podría agotarse.</p>
  <p><strong>Examina cada solicitud</strong><br>Consulta por proyecto el modelo, las lecturas y escrituras en caché y la salida de cada solicitud. Calcula cuánto costaría usar otro modelo.</p>
  <p><strong>Distingue las cuentas y sus cuotas</strong><br>Desde la compilación 66, Token Lens identifica las cuentas de Codex y permite marcar las cuotas compartidas. Los alias y los colores solo se guardan en tu Mac.</p>
</td>
</tr>
</table>

[↗ Panel en inglés](./docs/images/overview-en.png)

## Primeros pasos

1. Necesitas un Mac con chip de Apple y macOS 26 o posterior. Descarga el archivo que termina en `macOS-arm64.zip` desde la [página de versiones](https://github.com/Wiiokk/TokenLens/releases/latest).
2. Comprueba la procedencia del archivo, descomprímelo y mueve `Token Lens.app` a Aplicaciones. La app tiene una firma local y no está notarizada por Apple.

Para leer los registros locales no necesitas una clave de API. La consulta automática de la cuota de Codex y la actualización de los tipos de cambio están activadas de forma predeterminada. Puedes desactivarlas en Ajustes. El símbolo ≈ indica una estimación. Consulta la factura para conocer el importe real.

[**Guía de uso →**](./docs/guide.es.md)

## Clientes compatibles

Activa cada cliente en **Ajustes → Fuentes de datos**. En la barra lateral, abre **Fuentes de datos** para ver el número de archivos y la actividad reciente. Para leer sesiones comprimidas necesitas `zstd`.

| Servicio | Datos disponibles |
| --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Sesiones activas y archivadas de Codex en `~/.codex` o `$CODEX_HOME`. |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Registros de Claude Code y tareas de Cowork. Conecta claude.ai para consultar la cuota. La sincronización de chats es opcional y está desactivada inicialmente. |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Antigravity** | Registros con recuentos de tokens en `~/.gemini`. Una CLI compatible con la sesión de Google iniciada permite consultar la cuota por modelo. |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | Registros de Harness. Solo necesitas una clave de API para consultar el saldo. Se guarda en el llavero de macOS. |

---

[Informar de un problema](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [Proponer una función](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [Informar de un problema de seguridad en privado](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [Condiciones de licencia](./LICENSE)
