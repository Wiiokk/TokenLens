<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <strong>Español</strong> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-es.jpg" width="1080" alt="Token Lens · ¿En qué gastaste tus tokens este mes?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Descargar para Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ Descargar el tráiler · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.es.md">Guía de uso</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">Novedades</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# ¿En qué gastaste tus tokens este mes?

Token Lens lee los registros de uso que guardan en tu Mac las herramientas de IA. Compara **Codex, Claude, Antigravity y DeepSeek**. Elige un día con un pico de actividad y sigue el rastro hasta el proyecto, la sesión y la solicitud que lo provocaron.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><img src="./docs/images/0.25/dashboard-operating-en.gif" width="992" alt="Panel de Token Lens con dos límites de uso, consumo acumulado y desglose de la caché"></a>
  <br><sub>Interfaz nativa de macOS · Las capturas y los vídeos usan datos de ejemplo</sub>
</p>

<details>
<summary>Ampliar el panel</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-es-dark.png">
    <img src="./docs/images/0.25/dashboard-es-light.png" width="1080" alt="Panel de Token Lens con dos límites de uso, consumo acumulado y desglose de la caché">
  </picture>
</p>

</details>

### En acción en el Mac · inglés

[**01:00** · Descargar el tráiler](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Funciones](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Demostración completa](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Capítulos**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

## Un vistazo sin salir del editor

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><img src="./docs/images/0.25/hud-en.gif" width="400" alt="La barra se abre, cambia de proveedor y muestra una respuesta nueva"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>¿Me quedará cuota hasta el próximo reinicio?</strong><br>Pasa el puntero por la muesca o la cápsula de la parte superior de la pantalla. Haz clic en un proveedor para ver la cuota restante, la hora de reinicio y, si hay suficiente historial, una previsión.</p>
  <p><strong>¿Cuánto consumió esta tarea?</strong><br>Activa <strong>Boost</strong> y elige un proyecto. El contador suma las solicitudes nuevas y el gráfico del último minuto muestra cuándo llegaron.</p>
  <p><strong>¿Tengo algo pendiente de responder?</strong><br>La barra distingue entre respuestas, preguntas y solicitudes de aprobación. Las dos últimas permanecen visibles de forma predeterminada. Si quieres compañía, invita a Ling a tu escritorio.</p>
</td>
</tr>
</table>

## Investiga una sesión costosa

Abre **Sesión → Cronología** y selecciona una barra. Compara la entrada nueva, el razonamiento, la salida y las lecturas de caché con el gráfico de contexto inferior. Si el cliente no registra identificadores de turno, verás cada solicitud por separado. **Ejecución** sitúa las llamadas a herramientas y las respuestas del modelo en una misma línea de tiempo.

<details>
<summary><strong>Explorar la cronología de una sesión de ejemplo</strong></summary>

![Explorar la cronología de una sesión de ejemplo](./docs/images/0.25/sessions-en.png)

Archivar una sesión y guardar el texto completo son opciones independientes. Puedes activar el almacenamiento local cifrado de las conversaciones y elegir por separado si quieres guardar las entradas y salidas de herramientas.

</details>

## Empieza en tres pasos

1. Descarga y descomprime el ZIP y mueve **Token Lens.app** a Aplicaciones. La app está firmada localmente y no cuenta con la notarización de Apple. Si ya la usas, elige **Buscar actualizaciones** en la app.
2. Abre **Fuentes de datos** y comprueba que se puedan leer los registros de la carpeta de tu cliente. El recuento local funciona sin clave de API.
3. Elige un proveedor y un intervalo de fechas. Pulsa **⌘2** para inspeccionar una solicitud. Puedes usar el idioma del sistema o elegir uno de los ocho disponibles en **Ajustes → General**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Guía de uso](./docs/guide.es.md)

## Clientes compatibles

| Clientes compatibles | Datos disponibles |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Sesiones de Codex activas y archivadas, historial de cuotas por cuenta y límites compartidos cuando el proveedor los comunica. Los registros locales de Codex no bastan para medir el chat web. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Uso de Claude Code y Cowork, límites comunicados y sincronización opcional de chats de claude.ai. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Pasos con datos de uso en la app de escritorio, el IDE y la CLI. Una CLI compatible con sesión iniciada puede proporcionar cuotas por modelo. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Sesiones de Harness y solicitudes identificables de DeepSeek. Para consultar el saldo de la cuenta necesitas una clave de API. |

**≈** indica una estimación. El coste equivalente de la API se calcula con las tarifas conocidas. Si falta una tarifa, los tokens se siguen contando. Consulta la factura del proveedor para conocer los cargos reales.

## Qué se guarda en tu Mac

El índice de uso se guarda en el Mac. La consulta automática de cuota de Codex y la actualización del tipo de cambio están activadas de forma predeterminada. Las consultas de cuenta y precios, la sincronización opcional y las actualizaciones usan la red. Revisa los archivos exportados y oculta los nombres de proyectos antes de compartirlos. No publiques credenciales, registros sin filtrar ni conversaciones en las incidencias.

[Liquid Glass · HUD · Ling](./docs/guide.es.md#desktop)

---

**[Apoyar a Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Informar de un error o proponer una función](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Comunicar un problema de seguridad en privado](./SECURITY.md) &nbsp; · &nbsp; [Licencia](./LICENSE)

Las versiones oficiales se pueden usar gratis con fines personales y no comerciales. El código está disponible para consulta. La modificación, la redistribución y el uso comercial requieren permiso previo por escrito. El código de terceros conserva su propia licencia. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
