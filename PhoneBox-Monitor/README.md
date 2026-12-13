# Monitor de FPS para PhoneBox

FPS de cualquier programa, temperaturas y uso del PC en el móvil. Funciona sobre [PhoneBox](https://github.com/ersinkoc/phonebox), de Ersin KOÇ.

## Instalar

1. Abre PhoneBox en el PC.
2. Ejecuta `INSTALAR.bat` y acepta el permiso de administrador. Descarga PresentMon y arranca solo al iniciar sesión.
3. En PhoneBox, ve a Páginas, Importación, y elige `paginas/PhoneBox-Rendimiento.json`.

Para la temperatura de la CPU, abre LibreHardwareMonitor como administrador y activa `Options > Remote Web Server > Run`.

## Cómo leerlo

Con un juego abierto salen sus FPS. Sin juego salen los del escritorio, que con la pantalla quieta pueden ser 0 o 1.

## Si algo falla

- **Sin señal:** comprueba que PhoneBox está abierto y mira `collector.log` en `%LOCALAPPDATA%\PhoneBoxMonitor`.
- **No llegan FPS:** ejecuta `DIAGNOSTICO.bat` y revisa `diagnostico.txt`.
- **No descarga PresentMon:** bájalo de su [página de versiones](https://github.com/GameTechDev/PresentMon/releases) y ponlo en la carpeta de instalación.

Para quitarlo, `DESINSTALAR.bat`.

---

[Volver al inicio](../README.md). © 2026 David Montero Feito. [Licencia](../LICENSE).
