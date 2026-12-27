[← Token Lens](../README.es.md) · [English](guide.en.md) · [简体中文](guide.zh-CN.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · **Español** · [Français](guide.fr.md) · [Deutsch](guide.de.md) · [Português (Brasil)](guide.pt-BR.md)

# Guía de Token Lens

Consulta cuánto te queda de cuota y sigue el consumo de cada proyecto hasta la solicitud que lo generó. Token Lens analiza los registros que los clientes guardan en tu Mac.

## Instalación e idioma

1. Necesitas un Mac con chip de Apple y macOS 26 o posterior. Descarga el archivo que termina en `macOS-arm64.zip` desde la [página de versiones](https://github.com/Wiiokk/TokenLens/releases/latest).
2. Comprueba la procedencia del archivo, descomprímelo y mueve `Token Lens.app` a Aplicaciones. La app tiene una firma local y no está notarizada por Apple.
3. Puedes elegir entre ocho idiomas. La app sigue el idioma del sistema de forma predeterminada. Para cambiarlo, abre **Ajustes → General → Idioma**, elige **Español** y vuelve a abrir la app.

## Conectar los clientes

Activa cada cliente en **Ajustes → Fuentes de datos**. En la barra lateral, abre **Fuentes de datos** para ver el número de archivos y la actividad reciente. Para leer sesiones comprimidas necesitas `zstd`.

| Servicio | Datos disponibles |
| --- | --- |
| ChatGPT / Codex | Sesiones activas y archivadas de Codex en `~/.codex` o `$CODEX_HOME`. |
| Claude | Registros de Claude Code y tareas de Cowork. Conecta claude.ai para consultar la cuota. La sincronización de chats es opcional y está desactivada inicialmente. |
| Antigravity | Registros con recuentos de tokens en `~/.gemini`. Una CLI compatible con la sesión de Google iniciada permite consultar la cuota por modelo. |
| DeepSeek | Registros de Harness. Solo necesitas una clave de API para consultar el saldo. Se guarda en el llavero de macOS. |

## Entender el consumo

Pulsa **⌘1** para elegir un servicio y un periodo en el panel. **⌘2** abre las solicitudes y **⌘3** muestra las tendencias. Con la app activa, usa **⌘⇧M** para mostrar u ocultar el panel de la barra de menús y **⌘R** para actualizar los datos.

**⌘4**, **⌘5** y **⌘6** abren Modelo, Proyecto y Sesión. Usa **⌘7** para Horas activas, **⌘8** para Fuentes de datos y **⌘9** para Flujo de uso. **⌘⇧E** abre Ejecución y **⌘⇧A** abre Agentes.

Cambia de cuenta en Codex. Con la comprobación automática activada, cuando Token Lens detecta un cambio oculta la lectura anterior mientras verifica la cuenta. Si falla, pulsa Actualizar. Haz clic en el nombre junto a la cuota para consultar la última lectura y el próximo reinicio de cada cuenta. El lápiz permite asignar un alias y un color locales.

Si has confirmado que ChatGPT y Codex comparten cuota y el cliente solo indica Codex, marca la opción de cuota compartida al editar esa cuenta. Los límites que el cliente comunica por separado se mantienen independientes. **≈** indica una estimación. Cuando el consumo local no explica una caída importante, se muestra la lectura medida y se excluye ese intervalo de la calibración. El coste equivalente de la API puede diferir de la factura real.

## Ritmo de consumo y ahorro de energía

En modo normal y en Boost, el minigráfico del panel actualiza las barras, la dirección y el barrido de luz cada 30 segundos. El barrido solo se repite si cambia la lectura o el periodo. En Boost, la cifra de cuota sigue actualizándose en tiempo real. Si hay un solo límite y ambas tendencias están disponibles, la vista alterna entre el corto y el largo plazo cada 60 segundos.

Cuando hay suficientes datos y espacio, el gráfico muestra el cambio relativo en el ritmo de consumo. **+25 %** indica que el consumo medio por minuto fue un 25 % mayor en la segunda mitad del periodo que en la primera.

Al cambiar rápidamente de página, Token Lens reutiliza las tablas y pausa las animaciones ocultas. Con la ventana principal oculta, agrupa los análisis más costosos. Si la pantalla se bloquea o se apaga, el HUD y su halo se ponen en pausa.
<a id="desktop"></a>
## Barra flotante, sesiones y Ling

Elige la posición de la barra flotante en Ajustes. Pasa el puntero por la muesca o la cápsula para abrirla. Haz clic para cambiar de proveedor. Personaliza la iluminación durante el trabajo y el reposo, la duración de los avisos y la permanencia de las preguntas y aprobaciones.

La curva muestra el último minuto. Boost cuenta el uso desde que lo activaste. En Sesión → Cronología, pulsa una barra para ver las llamadas del turno. Las líneas discontinuas indican dónde se comprimió el contexto según el registro.

En los ajustes de apariencia puedes elegir Liquid Glass y ajustar la transparencia y la cuadrícula. Abre Ling en la barra lateral para ofrecerle algo de comer o iniciar un temporizador de concentración. Sus ajustes incluyen avisos y ahorro de energía.

Archivar una sesión cambia su clasificación. Para guardar el texto íntegro en el Mac de forma cifrada, activa la opción en General. Las entradas y salidas de herramientas tienen un control independiente. Revisa los archivos antes de compartirlos.

[▶ 06:19 · English](watch.en.md)

## Privacidad y actualizaciones

El historial se guarda en tu Mac. La consulta automática de la cuota de Codex y la actualización de los tipos de cambio usan la red y están activadas de forma predeterminada. En **Ajustes → General** puedes buscar actualizaciones y abrir el registro de diagnóstico. Antes de compartir un CSV o una captura, revisa los nombres, las horas y los importes. Mantén en privado las credenciales y los registros completos.

[Guía detallada en inglés](guide.en.md) · [Cambios](../CHANGELOG.md) · [Apoyar el proyecto](../SUPPORT.md) · [Licencia](../LICENSE)
