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
  <a href="#start">Instalación</a> &nbsp; · &nbsp; <a href="#flow">Uso y coste</a> &nbsp; · &nbsp; <a href="#live">Cuota</a> &nbsp; · &nbsp; <a href="#turns">Sesiones</a> &nbsp; · &nbsp; <a href="#work">Agentes</a> &nbsp; · &nbsp; <a href="#projects">Proyectos</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">Compatibilidad</a> &nbsp; · &nbsp; <a href="#help">Preguntas</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-es-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-es-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="Panel de Token Lens con dos límites de uso, consumo acumulado y desglose de la caché" width="992"></picture></a>
  <br><sub>Interfaz nativa de macOS · Las capturas y los vídeos usan datos de ejemplo · Las demostraciones adicionales usan la interfaz en inglés</sub>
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

<a id="flow"></a>

## ¿Cómo puede el 61,3 % de los tokens suponer solo el 6,4 % del coste?

En este mes de ejemplo, **36,4 de los 59,3 millones de tokens** proceden de lecturas de caché. Al aplicar las tarifas de las API, esas lecturas suman **6,77 USD** de un total estimado de **105,11 USD**. Estos modelos cobran menos por leer la caché que por procesar entradas nuevas.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="El flujo de ocho proyectos destaca las lecturas de caché y cambia de tokens a coste estimado sobre los mismos 560 registros" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">En tokens · 61,3 %</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">En coste · 6,4 %</a></sub>
</p>

Abre **Flujo de uso** (⌘9). Sigue una banda desde el proyecto hasta el modelo, selecciona **Lectura de caché** a la derecha y cambia a **Equivalente de API**. La línea inferior indica el peso de la selección sobre el total. Dentro del gráfico verás cómo se reparte esa selección.

Para ver las llamadas, abre **Flujo de solicitudes** (⌘2). Filtra por proyecto o modelo y despliega una respuesta para comparar la entrada nueva, las lecturas de caché y la salida. Puedes exportar solo las filas filtradas a CSV.

<details>
<summary>¿Cuánto costaría el mismo uso con otro modelo?</summary>

Selecciona una fila en **Sesión** y elige **Comparar costes de modelos**. En este otro ejemplo, las mismas 160 solicitudes suman **41,89 USD** con una tarifa y **4,61 USD** con la otra. Solo cambian los precios unitarios. La simulación no reenvía las instrucciones ni predice la calidad de la respuesta.

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="¿Cuánto costaría el mismo uso con otro modelo?"></a>
</p>

</details>

<a id="live"></a>

## Un vistazo sin salir del editor

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="La cápsula de una pantalla sin muesca se abre, cambia de ChatGPT a Antigravity y se cierra" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="Lecturas y reinicios de cuota junto a la actividad local de los proyectos"></a>
</p>

<p><strong>¿Me quedará cuota hasta el próximo reinicio?</strong><br>Pasa el puntero por la muesca o la cápsula de la parte superior de la pantalla. Haz clic en un proveedor para ver la cuota restante, la hora de reinicio y, si hay suficiente historial, una previsión.</p>

<p><strong>¿Tengo algo pendiente de responder?</strong><br>Los avisos distinguen entre respuestas, preguntas y solicitudes de aprobación. Por defecto, las preguntas y las aprobaciones quedan visibles.</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="Una respuesta nueva aparece bajo la muesca y se recoge al cerrarla" width="520"></picture></a><br><sub>El círculo de la × marca el tiempo restante. Si cierras el aviso, la aprobación sigue pendiente.</sub>
</p>

### Mide solo esta tarea

Activa **Boost** antes de refactorizar y elige el proyecto. Las demás sesiones pueden seguir trabajando. El contador parte de cero, la curva cubre el último minuto y el panel conserva el total de hoy. El historial se mantiene al detener Boost.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="El contador de Boost y la última solicitud sobre las cuotas de cinco horas y de la semana"></a>
</p>

<details>
<summary>Compara el ritmo reciente con la tendencia a largo plazo y los reinicios de cuota</summary>

Una ráfaga de solicitudes puede mover las barras a corto plazo mientras el ritmo a largo plazo sigue estable. Pulsa las barras para ver ambos intervalos. Su duración se adapta a la actividad reciente.

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="El intervalo corto aún reúne muestras y el largo ya muestra una tendencia"></a>
</p>

Las barras cuentan tokens locales. La previsión se ajusta con las lecturas de tu cuenta. Cada cuenta de Codex conserva su propio historial. Ábrelo para ver qué proyectos estaban activos antes y después de un reinicio.

</details>

<a id="turns"></a>

## ¿Qué pasó en el turno 47?

El turno seleccionado añadió **12,7 mil tokens** y leyó **7,82 mil** de la caché. El gráfico superior muestra los tokens nuevos de cada turno. La curva inferior sigue el contexto ocupado. Las líneas discontinuas señalan las compactaciones que registró el cliente.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="Detalle del turno 47, curva de contexto, límite de 272 mil tokens y marcas de compactación"></a>
</p>

Abre **Sesión → Cronología** y selecciona una barra. Compara la entrada nueva, el razonamiento, la salida y las lecturas de caché con el gráfico de contexto inferior. Si el cliente no registra identificadores de turno, verás cada solicitud por separado. **Ejecución** sitúa las llamadas a herramientas y las respuestas del modelo en una misma línea de tiempo.

<details>
<summary><strong>Explorar la cronología de una sesión de ejemplo</strong></summary>

![Explorar la cronología de una sesión de ejemplo](./docs/images/0.25/sessions-en.png)

Archivar una sesión y guardar el texto completo son opciones independientes. Puedes activar el almacenamiento local cifrado de las conversaciones y elegir por separado si quieres guardar las entradas y salidas de herramientas.

</details>

<a id="work"></a>

## ¿Qué agente necesita una respuesta?

Abre **Agentes** (⇧⌘A). Aquí dos de las tres sesiones esperan una respuesta. Selecciona una para consultar la tarea, volver al cliente de origen o redactar un mensaje para una CLI local compatible.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio y Orbit Notes esperan una respuesta mientras Gallery sigue trabajando"></a>
</p>

### ¿En qué se fueron esos dos minutos y medio?

En **Ejecución** (⇧⌘E), el primer token llegó a los **4,6 segundos**. Las herramientas estuvieron activas **2 min 2 s** de los **2 min 30 s** que duró la tarea. Varias barras se solapan. Sumar sus duraciones contaría los mismos segundos dos veces. Quedan **28 segundos** sin atribuir.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="Comandos, conector, búsqueda y subagente en paralelo sobre el mismo eje de tiempo"></a>
</p>

<a id="projects"></a>

## Del día de más actividad al mapa del mes

Fija un día en **Tendencias** (⌘3), compara dos periodos y agrupa la diferencia de coste por proyecto o modelo. El gráfico de cascada muestra qué variaciones se compensan. En **Modelo** (⌘4), compara velocidad, latencia y esfuerzo de razonamiento si el cliente los registra.

En este **mapa mensual** aparecen ocho proyectos. El tamaño representa los tokens, el color identifica el modelo principal y las líneas unen proyectos activos el mismo día. En **Proyecto** (⌘5) puedes recorrer las sesiones y los hitos de cada uno.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="Mapa mensual de ocho proyectos conectados por días de actividad compartidos"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="Informe semanal de 204 solicitudes con los nombres, títulos e importes ocultos"></a>
</p>

Antes de compartir el **informe semanal**, decide si quieres incluir nombres de proyectos, títulos de sesiones e importes. Revisa la vista previa antes de guardar el PNG. Si compartes un CSV, comprueba las horas, los modelos y los costes aunque uses alias.

<details>
<summary>Reproduce un día de trabajo por proyectos</summary>

En **Horas activas** (⌘7), alterna el mapa de calor entre tokens, solicitudes y coste. Reproduce un día para seguir cada proyecto en su propia fila. La reproducción salta los periodos sin actividad.

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="Reproduce un día de trabajo por proyectos"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass, el HUD de escritorio y Ling

Fíjate en los colores del fondo que se ven a través de la barra lateral al mover la ventana. En **Ajustes → Aspecto** puedes ajustar la transparencia y la cuadrícula. Para el HUD, elige el material, la iluminación en actividad y en reposo y la duración de los avisos.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="Una ventana nativa de Liquid Glass se desplaza por el escritorio del Mac" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="Ling salta al anillo de la señal en la escena final del tráiler" width="411"></picture></a><br><sub>En el tráiler verás Liquid Glass grabado en el Mac en 00:15 y el salto de Ling en 00:55</sub>
</p>

Puedes invitar a **Ling** al escritorio desde la barra lateral. Inicia un temporizador de concentración, consulta el uso de hoy o dale algo de comer. Un corazón señala sus aperitivos favoritos.

<details>
<summary>El temporizador de 25 minutos de Ling y el uso de hoy por modelo</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="El temporizador de 25 minutos de Ling y el uso de hoy por modelo"></a>
</p>

</details>

<a id="start"></a>

## Empieza en tres pasos

1. Descarga y descomprime el ZIP y mueve **Token Lens.app** a Aplicaciones. La app está firmada localmente y no cuenta con la notarización de Apple. Si ya la usas, elige **Buscar actualizaciones** en la app.
2. Abre **Fuentes de datos** y comprueba que se puedan leer los registros de la carpeta de tu cliente. El recuento local funciona sin clave de API.
3. Elige un proveedor y un intervalo de fechas. Pulsa **⌘2** para inspeccionar una solicitud. Puedes usar el idioma del sistema o elegir uno de los ocho disponibles en **Ajustes → General**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Guía de uso](./docs/guide.es.md)

<a id="clients"></a>

## Clientes compatibles

| Clientes compatibles | Datos disponibles |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Sesiones de Codex activas y archivadas, historial de cuotas por cuenta y límites compartidos cuando el proveedor los comunica. Los registros locales de Codex no bastan para medir el chat web. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Uso de Claude Code y Cowork, límites comunicados y sincronización opcional de chats de claude.ai. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Pasos con datos de uso en la app de escritorio, el IDE y la CLI. Una CLI compatible con sesión iniciada puede proporcionar cuotas por modelo. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Sesiones de Harness y solicitudes identificables de DeepSeek. Para consultar el saldo de la cuenta necesitas una clave de API. |

**≈** indica una estimación. El coste equivalente de la API se calcula con las tarifas conocidas. Si falta una tarifa, los tokens se siguen contando. Consulta la factura del proveedor para conocer los cargos reales.

Antigravity agrupa la actividad por cliente y puede incluir modelos de varios proveedores. Parte del uso puede aparecer en otras vistas. Sumar los cuatro totales puede duplicar solicitudes.

<a id="help"></a>

## Preguntas frecuentes

<details>
<summary>Se detectaron archivos. ¿Por qué está vacío el panel?</summary>

Comprueba el servicio y las fechas. En **Fuentes de datos** (⌘8), busca registros recientes con datos de uso. Los archivos comprimidos de Codex requieren **zstd**. Cuando el cliente termine de escribir, pulsa **⌘R** para actualizar.

</details>

<details>
<summary>Veo tokens. ¿Por qué aparece una raya en la cuota?</summary>

El registro local puede incluir el uso aunque el servicio aún no haya comunicado el límite. Comprueba la cuenta activa y la hora de la última lectura. La raya indica que falta la lectura. Es posible que aún te quede cuota.

</details>

<details>
<summary>¿Dónde puedo consultar el precio de un modelo nuevo?</summary>

Busca el ID exacto del modelo en **Ajustes → Precios** y revisa las reglas locales. Los tokens sin precio se incluyen en los gráficos. El coste solo suma los importes que se pueden calcular.

</details>

## Qué se guarda en tu Mac

El índice de uso se guarda en el Mac. La consulta automática de cuota de Codex y la actualización del tipo de cambio están activadas de forma predeterminada. Las consultas de cuenta y precios, la sincronización opcional y las actualizaciones usan la red. Revisa los archivos exportados y oculta los nombres de proyectos antes de compartirlos. No publiques credenciales, registros sin filtrar ni conversaciones en las incidencias.

[Liquid Glass · HUD · Ling](./docs/guide.es.md#desktop)

---

**[Apoyar a Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Informar de un error o proponer una función](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Comunicar un problema de seguridad en privado](./SECURITY.md) &nbsp; · &nbsp; [Licencia](./LICENSE)

Las versiones oficiales se pueden usar gratis con fines personales y no comerciales. El código está disponible para consulta. La modificación, la redistribución y el uso comercial requieren permiso previo por escrito. El código de terceros conserva su propia licencia. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
