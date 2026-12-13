# Vatio

Cuánto gasta tu PC y cuánto te cuesta.

## Instalar

1. Ejecuta `INSTALAR.bat`. No pide administrador.
2. En Ajustes, pon el precio del kWh de tu factura.

Arranca solo con Windows. Se abre desde el rayo azul junto al reloj (si no lo ves, está tras la flecha `^`). El panel vive en `http://localhost:8770`, una dirección que solo existe en tu PC.

## Precisión

La CPU y la gráfica se leen de sensores si es posible. Para la CPU hace falta LibreHardwareMonitor con `Options > Remote Web Server > Run`. El resto del PC y el monitor son estimaciones: con un enchufe medidor puedes ajustarlas. Al cambiar el precio se recalculan los días anteriores.

## En el móvil

Importa `PhoneBox-Vatio.json` en PhoneBox.

## Datos

Se guardan en `%LOCALAPPDATA%\Vatio`. `DESINSTALAR.bat` quita el programa y los conserva.

---

[Volver al inicio](../README.md). © 2026 David Montero Feito. [Licencia](../LICENSE).
