# BloomBuds 0.1.0-alpha.1
Experimental iOS companion for Redmi Buds 6 Pro. Independent, not affiliated with Xiaomi.

## Qué incluye
- Escaneo BLE y conexión manual; consulta de dispositivos conectados con servicio AF00.
- Inventario GATT, batería estándar si está disponible, escucha del canal RCSP y consulta manual GET_TARGET_INFO.
- Consola exportable (no guarda identificadores, datos de respuesta completos ni claves).
- Sin comandos de escritura de configuración, autenticación, OTA, pitidos ni cambios de volumen.
- Los controles ANC, EQ y batería individual aún no están implementados.

## Compilación
En macOS con Xcode y XcodeGen: `xcodegen generate`, abrir `BloomBuds.xcodeproj`, seleccionar un equipo de firma y compilar para iPhone. El workflow de GitHub Actions incluido crea una IPA sin firma para instalación con SideStore.

## Prueba
Conecta los Buds en Ajustes de iOS, abre el estuche y cierra la app de Xiaomi. Abre BloomBuds, busca, selecciona tus Buds y abre Lab. Si AF00 está listo, pulsa Consultar información RCSP una vez y comparte el registro. Si pide autenticación, se detiene. No es necesario olvidar el dispositivo ni reiniciarlo.

## Referencias
- https://github.com/AlexisHCD/OpenRedmiBuds/blob/main/docs/protocol.md — descripción del canal BLE y formato de mensajes.
- https://github.com/TIANLI0/EncoDeck/blob/main/docs/PROTOCOL_FINDINGS.md — referencias del protocolo RCSP y la consulta target-info; transporte de esa implementación es distinto.
- https://www.mi.com/mx/support/faq/details/KA-742074/ — compatibilidad BLE.

La compatibilidad del canal AF00 con la variante exacta de los Buds 6 Pro y su firmware debe confirmarse en iPhone real. No hay garantía de acceso a las funciones propietarias.
