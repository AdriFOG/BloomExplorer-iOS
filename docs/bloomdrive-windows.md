# BloomDrive — unidad de BloomExplorer en Windows

Estado: **Fase 1 experimental, transporte PC y contrato probado con datos sintéticos.** No está integrada en la IPA ni en el EXE actual; aún no monta una unidad.

## Experiencia objetivo

1. En PC Bridge: **Montar iPhone**, selector de letra libre (preferir B:; si ocupada, elegir otra).
2. Mostrar QR de un solo uso, 120 s. En BloomExplorer: **Compartir con PC**, elegir carpetas específicas y activar lectura/escritura explícitamente si se necesita. Todo apagado inicialmente. Mostrar nombre de PC, sesión activa, progreso y botón Desconectar.
3. La conexión TLS abre **BloomExplorer (B:)** en el Explorador de Windows. Cada raíz compartida es una carpeta independiente. Enumerar, abrir y leer bajo demanda; copiar PC→iPhone y viceversa. Crear, renombrar, editar y mover a Papelera según permisos. No se sincroniza todo el dispositivo.
4. Al salir de la sesión, revocar la conexión y desmontar esa unidad; no mostrar archivos almacenados en caché como si fueran actuales. Si no terminó una escritura, conservar original y comunicar el fallo. iOS puede suspender la app al bloquearla o llevarla al fondo: mantener la pantalla de compartir abierta durante la primera versión.

## Arquitectura y licencia

- Mantener PC Bridge 0.12.22 y Remote Vault sin cambios. Nuevo modo separado y transportes separados: jamás usar el TCP antiguo de backup/restore para archivos ordinarios sin cifrar.
- Windows: adaptador de sistema de archivos en espacio de usuario con **Dokan.NET** (MIT) y driver Dokany oficial firmado, instalado por el usuario por separado. Cargar dinámicamente la DLL compatible; no incluir el driver ni alterar Windows de forma automática. Fijar un par de versiones wrapper/driver compatible antes de compilar; distribuir con avisos y cumplir condiciones LGPL/MIT del driver y biblioteca. Revisión de licencias antes de publicar comercialmente. No asumir que la excepción FLOSS de WinFsp cubre la licencia PolyForm Noncommercial.
- WebDAV nativo no es la primera opción por límites de transferencia/metadatos y configuración de WebClient. No modificar registro, firewall global, firma SMB ni seguridad de Windows.
- Python PC Bridge conserva UI; el adaptador .NET puede comunicarse con el proceso PC mediante named pipe autenticado y restringido al SID del usuario actual; no exponer IPC en LAN. Alternativamente, el adaptador puede ser un proceso independiente que implemente el transporte BLDR1 directamente. Elegir tras un prototipo Windows.
- iPhone inicia NWConnection al PC (no listener público): TLS 1.3, verificación de huella SHA-256 exacta del certificado efímero recibido en QR, prueba token 256-bit de un solo uso. Conexión únicamente a IPv4 privada y misma subred /24; no acceso WAN, port forwarding o relays. Mantener un único canal activo, cerrar tras inactividad/salida/lock. No reutilizar contraseñas del Vault ni registrar QR, secretos, nombres/rutas personales.
- PC no tiene acceso a rutas absolutas iOS. iOS confirma cada raíz explícita de archivos normales, conserva las URLs security-scoped exactas y comprueba su autorización en cada operación. No se exporta Application Support, Keychain, contenedores ajenos, Vault, archivos internos de papelera ni directorios de staging. Verificar que una raíz elegida no sea ancestro ni descendiente del Vault u otras áreas privadas. En caso de alias o enlace, fallar cerrado. Proteger también carpetas sensibles anidadas. Impedir que la UI pública o una petición remota habilite permisos por sí sola.

### Protocolo BLDR1

QR: `BLDR1:<IPv4>:<port>:<sha256 certificado hex>:<token hex 64>`. Tras TLS y validación de pin, el iPhone manda 32 bytes del token y luego frame HELLO solo tras aprobación del usuario. HELLO: {version:1,kind:"hello",roots:[{id:<UUID aleatorio>,label:<nombre Windows>,writable:<bool>}]}. Ninguna ruta del teléfono.

Cada frame: longitud uint32 big endian del JSON UTF-8 (1..262144), JSON estricto con body_size (0..1048576), después exactamente body_size bytes binarios. Se permite una operación a la vez, IDs enteros monotónicos y respuesta con mismo ID. Si framing, ID, autenticación o tipos inválidos, desconectar. Respuesta éxito {version:1,id,ok:true,result:{...}}; error {version:1,id,ok:false,error:<código enumerado>}. El campo body_size es añadido a ambos en cable. Cada petición {version:1,id,op,root:<UUID>,parts:[componentes],args:{...}}. Componentes sin separadores, . ni .., ADS, nombres de dispositivo Windows ni prefijos internos. La validación PC es solo defensa adicional; iOS verifica de nuevo.

| op | args | result | datos |
|---|---|---|---|
| list | cursor (vacío inicio) | entries (hasta 512), next_cursor | ninguno |
| stat | {} | entry | ninguno |
| read | offset, count (<= 1 MiB), revision | revision, eof | bytes |
| mkdir | {} | revision | ninguno |
| rename | destination (componentes misma raíz), revision | revision | ninguno |
| trash | revision | {} | ninguno |
| write_begin | revision (vacía solo creación), truncate | handle UUID | ninguno |
| write_chunk | handle, offset | accepted | petición bytes |
| write_commit | handle, length, sha256 | revision | ninguno |
| write_abort | handle | {} | ninguno |

entry = {name,directory,size,modified_ms,revision}; revision identifica versión concreta, no se usa como credencial. Las páginas y el índice completo deben detectar colisiones de nombres casefold de Windows. Montaje inicialmente solo lectura hasta que las transacciones de escritura y conflictos estén validadas. Un error de comunicación detiene el montaje; no afirmar éxito antes de recibir commit confirmado.

## Siguiente implementación

1. [x] Selección de arquitectura. Contrato y PC transport con TLS efímero, raíz autorizada, framing estricto, chunks y manejo de errores. 15 tests sintéticos locales.
2. [ ] Swift iOS: selección de raíces ordinarias y modos, QR/pin, backend coordinado con ExplorerFileEngine y scope exacto, validación de identidad/revisión y manejo de suspensión. Enumerar/stat/read en primer paso; pruebas de escaping, cambios y enlaces. No tocar Vault.
3. [ ] Windows: adaptador Dokan.NET nativo x64, callbacks list/stat/read en B:, acceso solo al usuario actual, sin caché persistente de lectura, desmontar al perder sesión. Probar desde Explorador y PowerShell del Windows real. Driver oficial como prerequisito voluntario.
4. [ ] Escritura: staging temporal protegido por handle/raíz con límites de espacio, chunks por offset, comprobar longitud/SHA-256 y revisión original, commit coordinado/atómico. Nunca sobrescribir sin revisión válida; si conflicto conservar original y avisar. No truncar original durante CreateFile. Manejar Flush/Close y reemplazo de editores de escritorio de forma explícita; no retornar SUCCESS a Explorer antes de confirmación de commit. Si cancelación/conexión rota, limpiar staging de sesión sin tocar originales.
5. [ ] mkdir/rename; trash mediante la operación segura existente (restaurable), sin borrado permanente silencioso. Deshabilitar operaciones que aún no tienen semántica correcta. Cross-root move = copia, validación y confirmación por separado; nunca delete implícito tras fallo.
6. [ ] QA física: Windows 11 24H2 e iPhone 14 Pro, lectura/escritura de archivos de prueba de 100 MB y varios GB, Unicode, nombres incompatibles, iCloud no descargado, cancelación, permisos, conflictos, memoria y batería. Probar arrastre Explorer→B y B→Explorer, editar/guardar en B y comprobar contenido desde iPhone. No usar documentos privados o Vault reales.

## Referencias oficiales

- https://github.com/dokan-dev/dokan-dotnet — API de mount, wrapper MIT.
- https://github.com/dokan-dev/dokany — driver, licencia MIT/LGPL según componente.
- https://winfsp.dev/src/ — GPLv3 con excepción FLOSS, licencia comercial aparte.
- https://learn.microsoft.com/en-us/iis/publish/using-webdav/using-the-webdav-redirector — límites y configuración de WebClient.

## Descubrimiento automático (decisión de Adri, 26 dic)

Buscamos la experiencia de un servidor FTP de red, **sin introducir IP ni puerto y sin montar un disco manualmente**. No es necesario reemplazar BLDR1 por FTP: FTP estándar transmite credenciales y datos sin cifrar, y una ubicación FTP de Windows no equivale a una unidad virtual con semántica de edición. FTPS/SFTP podrían ser integraciones opcionales futuras, no una razón para debilitar el transporte.

### Flujo

- PC Bridge iniciado en una red privada: publica un servicio Bonjour/DNS-SD `_bloomdrive._tcp.local.` mientras el usuario permite recibir conexiones. El anuncio solo contiene versión del protocolo, identificador opaco y puerto; jamás token, certificado secreto, rutas o etiquetas de carpetas.
- En iPhone, al activar **Compartir con PC**, usar NWBrowser para descubrir el Bridge. No hace falta anunciar un servidor de archivos abierto en el teléfono: el iPhone inicia la conexión TLS y el PC aparece automáticamente al recibir el saludo autenticado. El Bridge puede mostrar «iPhone detectado» y montar una letra libre después de que se autorice la sesión. No escanear direcciones al azar ni abrir puertos en otros equipos.
- Primera conexión: QR existente u otro emparejamiento de presencia física con autenticación equivalente; no confiar en coincidencia de nombre, IP o TXT mDNS. Después, opción explícita «Recordar esta PC / Montar automáticamente» (desactivada por defecto), con identidades de dispositivo persistentes guardadas en Keychain de iOS y almacenamiento protegido de Windows. Autenticar ambos pares y firmar un reto fresco vinculado a la sesión/certificado TLS; nunca reutilizar ni anunciar el QR de una sola sesión.
- El PC conocido monta automáticamente después de un HELLO válido y de comprobar que las carpetas de ese momento siguen compartidas por el usuario. No ampliar permisos de escritura ni añadir el Vault. Mostrar estado, letra asignada y botón desconectar/revocar PC. Desmontar si se cierra la sesión, se bloquea iOS, cambia la red o la autorización.
- Mantener QR/IP manual como recuperación cuando mDNS esté bloqueado o la red aísle clientes, sin desactivar el firewall, la privacidad de red de iOS ni el cifrado.
- Implementación: agregar solo el tipo Bonjour usado a Info.plist y la explicación de acceso a red local. En Windows usar DNS-SD nativo o un wrapper validado; no introducir una dependencia de redistribución sin revisar licencia.

Validar: dos PC con mismo nombre, anuncio falso, certificado cambiado, QR caducado, expulsión de PC recordada, cambio de IP, desconexión, letra ocupada, redes públicas/aisladas, permisos revocados y montaje posterior sin copiar el contenido completo. No está implementado aún.

Fuentes: https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy ; https://developer.apple.com/documentation/network/nwbrowser ; https://learn.microsoft.com/windows/win32/api/windns/nf-windns-dnsservicebrowse ; https://www.rfc-editor.org/rfc/rfc2577.html .
