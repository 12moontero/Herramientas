# Guardian

Vigilante de conexiones y analizador de archivos para Windows 10 y 11.

## Antes de empezar

Ponlo en una carpeta propia, por ejemplo `C:\Guardian`. No lo dejes suelto en Descargas, porque Guardian nunca pone en cuarentena lo que hay en su carpeta.

| Archivo | Para qué |
|---|---|
| `Iniciar Guardian.bat` | Vigilar conexiones (pide administrador) |
| `Analizar.bat` | Analizar juegos, programas o APK (sin administrador) |
| `Deshacer.bat` | Emergencia: quita los bloqueos y el escudo |

## Vigilante

Cada conexión tiene un color: rojo es peligro, ámbar hay que revisarlo, azul es un rastreador y verde es normal.

- Empieza en modo seguro, solo avisa.
- La opción de cortar a los 3 segundos bloquea la red, no cierra programas.
- Un programa solo se cierra si tú pulsas Bloquear o Cuarentena.
- El escudo bloquea rastreadores, mineros y webs peligrosas mediante el archivo hosts. Se puede quitar cuando quieras.
- Las listas se descargan solas al abrirlo.

## Analizador

Arrastra un archivo o una carpeta a la ventana. Solo lee: no ejecuta, no extrae y no borra.

| Resultado | Significa |
|---|---|
| PELIGRO | Lo detecta Microsoft Defender |
| Sospechoso | Hay indicios fuertes |
| Revisar | Conviene mirarlo. Muchos juegos legítimos caen aquí |
| Sin indicios | No ha encontrado nada, que no es lo mismo que una garantía |

No puede abrir RAR, 7z ni ISO, ni comprimidos dentro de otros.

## Cuarentena

Mueve el archivo, no lo borra, y puedes restaurarlo. No toca nada de Windows, de Microsoft ni de Archivos de programa.

## En el móvil

Importa `PhoneBox-Guardian.json` en PhoneBox. Muestra el estado y los avisos mientras Guardian está abierto en el PC.

![Página de Guardian en el móvil](../assets/phonebox-guardian.png)

## Privacidad

Guardian no te hace anónimo. Los archivos `registro.csv`, `permitidos.txt` y `hosts.original` tienen datos de tu equipo: no los compartas.

---

[Volver al inicio](../README.md). © 2026 David Montero Feito. [Licencia](../LICENSE).
