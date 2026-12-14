# Señas

Demostración para Android del reconocimiento en vivo de dos señas aisladas de Lengua de Señas Colombiana: **Buenos días** y **Hambre**. Usa la cámara frontal, dibuja el seguimiento de las manos y ejecuta la comparación DTW en el teléfono. El APK de evaluación local, `build/senas-lsc50-local.apk`, carga 16 plantillas reales desde el primer arranque. El APK normal usa las plantillas que estén en `assets/templates.json`.

## Compilar e instalar en Windows

Se usó Flutter 3.47.7 y Dart 3.13.5, JDK 17 y el SDK de Android configurado con Flutter. Android 9 (API 28) es el mínimo del runtime nativo. Pub resolvió MediaPipe Vision 0.6.0 y Camera 0.12.2, fijados en `pubspec.lock`. La primera compilación puede descargar dependencias y el runtime nativo. El APK de demostración se firma con la clave de depuración de Android.

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release

$adb = Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'
& $adb devices -l
& $adb install -r .\build\senas-lsc50-local.apk
& $adb shell am start -n co.senas.senas/.MainActivity
```

El modelo oficial FP16 está en `assets/mediapipe/`, con SHA-256 `e2dab61191e2dcd0a15f943d8e3ed1dce13c82dfa597b9dd39f562975a50c3f8`. Si hay que regenerar el recurso, se puede ejecutar `dart run mediapipe_core:bundle_models`. Consulta la [ficha y licencia del modelo](https://huggingface.co/litert-community/MediaPipe-HolisticLandmarker), la [documentación Dart](https://pub.dev/documentation/mediapipe_vision/latest/) y la [cámara de la galería oficial](https://github.com/google/flutter-mediapipe/tree/main/gallery/lib/live).

## Datos y correspondencia

El [artículo de LSC50](https://www.nature.com/articles/s41597-024-04172-5) confirma las dos etiquetas y describe 543 puntos de la versión de Holistic que usaron sus autores: 33 de pose, 468 de cara y 21 por mano. El [registro de Figshare](https://api.figshare.com/v2/articles/27383016) tiene el campo de licencia vacío. El artículo se publica como CC BY-NC-ND 4.0 y el repositorio declara MIT para su código. El [notebook de los autores](https://github.com/BiomecanicaUniandes/LSC50/blob/main/LoadFiles.ipynb) muestra cómo leer los CSV por región. La extracción de landmarks no está publicada en ese repositorio.

La [tabla 2 del artículo](https://www.nature.com/articles/s41597-024-04172-5.pdf#page=6) identifica «Buenos días» como `0001` y «Hambre» como `0019`. Se descargaron por rangos HTTP 120 CSV, tres por ejecución, de `LANDMARKS/BODY_LANDMARKS`, `LANDMARKS/HANDS_LANDMARKS/LEFT_HAND_LANDMARKS` y `LANDMARKS/HANDS_LANDMARKS/RIGHT_HAND_LANDMARKS`. Cada región tiene una columna de índice sin nombre y encabezados `landmark_i_x`, `landmark_i_y`, `landmark_i_z`. Los tres CSV de una ejecución comparten el identificador clase/participante/repetición. Se unieron por índice de fotograma y se usaron 24 FPS y aspecto 1920:1080, según la cámara RGB corporal que los originó. El permiso de redistribuir plantillas derivadas del ZIP sigue sin aclararse, por lo que el APK con LSC50 queda como artefacto de evaluación local.

| Región | Correspondencia de columnas y resultados |
| --- | --- |
| Pose, 33 puntos | `BODY_LANDMARKS` → `poseLandmarks`. Índices 0 (nariz), 2 y 5 (ojos), 11 y 12 (hombros), 13 y 14 (codos) y 15 y 16 (muñecas). |
| Mano izquierda | `LEFT_HAND_LANDMARKS` → `leftHandLandmarks`. Índice 0 para la muñeca y 1–20 para los dedos en el orden de MediaPipe. |
| Mano derecha | `RIGHT_HAND_LANDMARKS` → `rightHandLandmarks`. El mismo orden y los mismos índices para esta mano. |
| Cabeza | La línea de los ojos de la pose corporal aporta la inclinación. Los puntos de la malla facial proceden de otra vista en LSC50. |

Las 16 plantillas del APK local corresponden a los CSV `{0001,0019}_{0000,0001}_{0000,0001,0002,0003}.csv` en las tres carpetas indicadas, ocho ejecuciones por seña. El participante `0002` se usó para calibración con cuatro ejecuciones por seña. Los participantes `0003` y `0004` se reservaron completos, con ocho ejecuciones por seña entre los dos. Los CSV y clips descargados están en `.dart_tool/lsc50/`.

## Resultados con ejecuciones reales

| Entrada | Personas | Intentos | Aciertos | Confusiones | Rechazos | Salidas adicionales |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| CSV, calibración | 0002 | 8 | 8 | 0 | 0 | 0 |
| CSV, prueba reservada | 0003 y 0004 | 16 | 16 | 0 | 0 | 0 |
| Video RGB, calibración a 12 FPS | 0002 | 4 | 4 | 0 | 0 | 0 |
| Video RGB, calibración a 8 FPS, versión 1.1 | 0002 | 4 | 3 | 0 | 1 | 0 |
| Video RGB, calibración a 8 FPS, versión 1.2 | 0002 | 4 | 4 | 0 | 0 | 0 |
| Video RGB, regresión a 12 FPS | 0003 y 0004 | 8 | 8 | 0 | 0 | 0 |
| Video RGB, regresión a 8 FPS | 0003 y 0004 | 8 | 8 | 0 | 0 | 0 |

En video se tomaron las repeticiones `0000` y `0001` de cada clase y persona. FFmpeg decodificó los clips RGB corporales a 640 × 360. Holistic Vision 0.6.0 volvió a detectar pose y manos a partir de cada fotograma. El segmentador y DTW son los mismos que usa Android. Los clips RGB son un subconjunto de los ejemplos CSV y ya se habían usado para evaluar la versión 1.0. A 8 FPS, la versión 1.0 acertó 0 de 8 clips reservados y la 1.1 acertó 8 de 8. A 12 FPS ambas acertaron 8 de 8. La prueba física y los falsos positivos de movimientos cotidianos siguen pendientes.

```powershell
$datos = '.dart_tool/lsc50/LANDMARKS'
dart run tool/lsc50.dart $datos calibrate 0.50 0.045
dart run tool/lsc50.dart $datos test 0.50 0.045
& ./tool/build_lsc50_local.ps1 -Landmarks $datos
```

Para repetir la evaluación RGB con FFmpeg en el PATH, genera un JSON local y ejecuta la prueba de escritorio.

```powershell
$json = dart --packages=.dart_tool/package_config.json tool/lsc50.dart $datos pack 0.50 0.045
[IO.File]::WriteAllText((Join-Path (Get-Location) '.dart_tool/lsc50-templates.json'), ($json -join [Environment]::NewLine))
flutter test --dart-define=LSC50_FPS=8 --dart-define=LSC50_RGB=.dart_tool/lsc50/VIDEOS/COLOR_BODY --dart-define=LSC50_TEMPLATES=.dart_tool/lsc50-templates.json tool/lsc50_rgb_test.dart
```

## Capturar ejemplos reales en desarrollo

```powershell
flutter run --debug --dart-define=CAPTURA=true
```

1. Pide a una persona que conozca LSC que haga cada seña. Usa un código como `P01`, elige la etiqueta y marca la autorización con la persona.
2. Pulsa **Capturar un ejemplo**, comienza en reposo, realiza una sola seña y baja las manos. «Ejemplo guardado» confirma el registro. Repite en sesiones con varias personas. Trata cada ejecución como una repetición independiente. Después de guardar al menos dos ejemplos por seña, el APK de desarrollo empieza a reconocer usando esas capturas. Para probarlo, haz las señas sin activar una nueva captura.
3. Mantén identificadores distintos para plantillas, ajuste y prueba final. Por ejemplo, `P01,P02` para plantillas, `P03` para ajuste y `P04` para la prueba final. La captura guarda las coordenadas normalizadas, la etiqueta, el código y un identificador de repetición en un archivo privado de la aplicación.

```powershell
$adb = Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'
$export = Start-Process -FilePath $adb -ArgumentList 'exec-out run-as co.senas.senas cat files/examples.jsonl' -NoNewWindow -Wait -PassThru -RedirectStandardOutput 'capturas.jsonl'
if ($export.ExitCode -ne 0) { throw 'No se pudieron exportar las capturas del APK de depuración.' }

dart run tool/examples.dart pack capturas.jsonl P01,P02
dart run tool/examples.dart evaluate capturas.jsonl P03
# Ajusta el comparador con P03 y prueba movimientos cotidianos antes de fijarlo.
dart run tool/examples.dart evaluate capturas.jsonl P04
flutter build apk --release
```

El comando `pack` muestra los totales por participante y palabra. `evaluate` rechaza participantes presentes en las plantillas y registra aciertos, confusiones, rechazos y distancias. Evalúa segmentos ya extraídos. El protocolo físico mide también los fallos de cámara y segmentación. Guarda las capturas de ajuste y prueba fuera de los recursos del APK.

## Reconocimiento

La app sigue la ruta de la galería: una sesión CameraX, captura YUV, conversión diferida de los cuadros que MediaPipe realmente procesa y `HolisticLandmarker` en `RunningMode.liveStream`. El paquete mantiene un cuadro en ejecución y un cuadro pendiente reemplazable. La app libera la sesión al pasar a segundo plano. La vista frontal se espeja en Android y el dibujo aplica ese mismo espejo. Las características de reconocimiento usan la orientación anatómica sin espejo.

La normalización multiplica las X por el aspecto de la imagen para trabajar en unidades isotrópicas. Las referencias de pose, incluidas las muñecas y los codos, usan el centro y la separación de los hombros. La inclinación de la cabeza se estima a partir de los ojos. Para cada mano, los dedos usan como origen la muñeca y como escala la distancia hasta el nudillo del dedo medio. El inicio requiere movimiento en una mano seguida en dos fotogramas. El segmentador busca la referencia entre 130 y 380 ms antes, incluye hasta 240 ms anteriores al inicio, tolera pausas internas y espera reposo o pérdida de seguimiento para cerrar cada segmento. Limita los segmentos a 3,8 s y exige seguimiento suficiente. Cada segmento válido produce una decisión y el reposo rearma la detección.

El comparador usa hasta 32 fotogramas por secuencia y el promedio de las dos distancias más cercanas de cada clase. «Hambre» usa un límite de distancia de 0,50 y un margen de 0,045. A partir de la versión 1.2, cuando «Buenos días» es la clase más cercana, el límite sube a 0,545 y el margen baja a 0,030 para admitir variantes similares. Un movimiento sin distancia o separación suficiente se rechaza. Los umbrales siguen siendo provisionales para la cámara frontal y el rechazo de movimientos cotidianos. Las pruebas unitarias cubren la tolerancia por clase, la ambigüedad, un giro de cabeza aislado y una seña a 8 FPS con un fotograma perdido.

## Prueba física de aceptación

1. Instala el APK con plantillas reales, activa el modo avión antes de abrirlo por primera vez y concede el permiso de cámara.
2. Comprueba la alineación de las líneas con ambas manos. Realiza cinco «Buenos días» y cinco «Hambre» en orden mezclado. Incluye dos «Hambre» consecutivos con una vuelta a reposo entre ambos.
3. Haz diez movimientos cotidianos, incluyendo tocarte la cara y ajustarte la camisa. Cuenta cada palabra activada durante esos diez movimientos.
4. Registra cuántos intentos acertó, confundió y rechazó la app. Cuenta también los intentos sin respuesta como rechazados y anota si hubo resultados duplicados.
5. Indica si la persona aportó plantillas y registra modelo de teléfono y versión de Android. Cierra y abre la app desde el selector de aplicaciones para comprobar la recuperación de la cámara.

| Persona | Aportó plantillas | Aciertos / 10 | Confusiones / 10 | Rechazos / 10 | Movimientos cotidianos con palabra / 10 |
| --- | --- | --- | --- | --- | --- |
| Pendiente | — | — | — | — | — |
