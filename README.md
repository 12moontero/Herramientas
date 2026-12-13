<div align="center">

<img src="assets/banner.svg" alt="Panel de PC, de David Montero Feito" width="100%">

<p>
  <a href="#vatio">Vatio</a> &nbsp;&nbsp;
  <a href="#guardian">Guardian</a> &nbsp;&nbsp;
  <a href="#monitor-de-fps">Monitor de FPS</a> &nbsp;&nbsp;
  <a href="#instalación">Instalación</a> &nbsp;&nbsp;
  <a href="../../archive/refs/heads/main.zip">Descargar</a> &nbsp;&nbsp;
  <a href="#licencia">Licencia</a>
</p>

</div>

Tres herramientas que he hecho para saber qué pasa en mi PC: cuánto gasta, con quién se conecta y a cuántos FPS va. Las tres pueden enseñarlo también en el móvil.

---

## Vatio

Apunta cada encendido del PC y lo traduce a kWh y euros, con calendario, meta diaria y un icono junto al reloj.

<img src="assets/vatio-light.png" alt="Vatio" width="100%">

<table><tr>
<td width="50%"><img src="assets/vatio-calendario.png" alt="Calendario de Vatio"></td>
<td width="50%"><img src="assets/vatio-dark.png" alt="Vatio en modo oscuro"></td>
</tr></table>

El consumo es una estimación: CPU y gráfica se leen de los sensores cuando se puede y el resto se calcula.

[Ver Vatio](Vatio/)

---

## Guardian

Vigila las conexiones y los puertos abiertos, avisa de lo raro y analiza juegos, programas o APK antes de abrirlos. Arranca en modo seguro: solo avisa, decides tú.

No sustituye a un antivirus. Trabaja junto a Microsoft Defender.

[Ver Guardian](Guardian/)

---

## Monitor de FPS

FPS, 1 % low, temperaturas y uso de GPU, CPU y RAM en el móvil.

<img src="assets/phonebox-fps.png" alt="Página de rendimiento en el móvil" width="100%">

[Ver el monitor](PhoneBox-Monitor/)

---

## En el móvil

<table><tr>
<td width="50%"><img src="assets/phonebox-guardian.png" alt="Página de Guardian"></td>
<td width="50%"><img src="assets/phonebox-vatio.png" alt="Página de Vatio"></td>
</tr></table>

<sub>Las capturas usan datos de ejemplo.</sub>

Estas páginas son mías, pero funcionan sobre **PhoneBox, que no lo es**. PhoneBox es una aplicación de [Ersin KOÇ](https://github.com/ersinkoc) con licencia MIT.

**[Descargar PhoneBox desde su repositorio oficial](https://github.com/ersinkoc/phonebox)**

---

## Instalación

Necesitas Windows 10 u 11.

1. [Descarga el repositorio](../../archive/refs/heads/main.zip) y descomprímelo entero.
2. Abre la carpeta de la herramienta que quieras y sigue su guía.
3. Para verlo en el móvil, instala PhoneBox e importa el archivo `.json` de esa herramienta.

| Herramienta | Se abre con | Página para el móvil |
|---|---|---|
| Vatio | `INSTALAR.bat` | `PhoneBox-Vatio.json` |
| Guardian | `Iniciar Guardian.bat` | `PhoneBox-Guardian.json` |
| Monitor de FPS | `INSTALAR.bat` | `paginas/PhoneBox-Rendimiento.json` |

## Gracias a

[PhoneBox](https://github.com/ersinkoc/phonebox), [PresentMon](https://github.com/GameTechDev/PresentMon), [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor), las listas de [StevenBlack](https://github.com/StevenBlack/hosts) y [NoCoin](https://github.com/hoshsadiq/adblock-nocoin-list), y [abuse.ch](https://abuse.ch).

## Licencia

Copyright © 2026 David Montero Feito. Todos los derechos reservados.

Puedes descargarlo y usarlo. No puedes modificarlo, redistribuirlo ni venderlo. El texto completo está en [LICENSE](LICENSE).
