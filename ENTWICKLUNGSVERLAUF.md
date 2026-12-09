# Entwicklungsverlauf – Logic Velocity Fader

Stand: 9. Dezember 2026  
Letzte gebaute Version: **0.24**

Diese Datei fasst Ziel, wichtige Änderungen, Testergebnisse und den aktuellen
Stand zusammen. Sie ist kein wörtliches Chatprotokoll.

## Ziel

Ein BCF2000-Fader sollte die **gespeicherte Velocity ausgewählter Noten** im
Logic-Pro-Piano-Roll-Editor verändern. Es geht nicht um MIDI-CC-Automation und
nicht nur um einen Velocity-Effekt während der Wiedergabe.

Standardzuordnung: MIDI-Kanal 1, CC 85. In der App lassen sich Kanal und CC
auswählen.

## Entwicklung und Tests

- **Prototyp / Versionen 0.1–0.3:** Eine eigenständige macOS-App mit Swift,
  CoreMIDI und Accessibility entstand. Anfangs gab es Probleme mit der
  Logic-Pro-Erkennung und der Bedienungshilfen-Berechtigung. Ein manueller
  Accessibility-Test konnte den Logic-Regler von 88 auf 89 und zurück setzen.
  Das bewies aber noch keine zuverlässige Fader-Steuerung.
- **Version 0.4:** MIDI-Kanal und CC wurden in der GUI einstellbar.
- **Versionen 0.5–0.9:** Rücklesen, Hintergrundverarbeitung, Skalierung anhand
  des Accessibility-Bereichs und eine gezieltere Suche des Velocity-Reglers
  wurden ergänzt. Die Skalierung und Reaktion blieben unzuverlässig.
- **Version 0.12:** Der Nutzer beschrieb diese Version als besser, meldete aber
  weiterhin Probleme mit Extremwerten und der Bewegung nach Richtungswechseln.
- **Versionen 0.13–0.16:** Die App versuchte, Abweichungen zwischen
  Schreibauftrag und sofortigem Accessibility-Readback durch Wiederholungen zu
  beheben. Das Readback war nachweislich verzögert; Wiederholungen konnten
  ältere Werte erneut senden. In Version 0.16 waren bis zu 40 Wiederholungen
  möglich. Diagnoseläufe zeigten deutliche Abweichungen, etwa CC 127 mit einem
  Readback von nur 98.
- **Version 0.17:** Readback und darauf beruhende Wiederholungen wurden
  entfernt. Die App sollte damit nur noch den angeforderten Wert senden und
  nicht Logic’ aktuellen Velocity-Wert anzeigen.
- **Versionen 0.18–0.20:** Der erste empfangene CC-Wert wurde als
  Controller-Ausgangsposition behandelt; erst eine Änderung löste einen
  Schreibvorgang aus. Die künstliche 20-ms-Wartezeit wurde entfernt. Danach
  wurde jeder weitere CC-Wert einzeln über eine serielle Queue gesendet. Das
  Verlaufspanel wurde auf Wunsch entfernt.
- **Version 0.21:** Wartende Schreibwerte wurden auf den jeweils neuesten Wert
  zusammengefasst. Der Nutzer berichtete zunächst bessere Annäherung an die
  Extremwerte, aber noch ein geringes Richtungsproblem. In einem späteren
  Vergleich erreichte diese Variante die Extremwerte jedoch schlechter.
- **Version 0.22:** Die Einzelübertragung aus Version 0.20 wurde
  wiederhergestellt. Der Nutzer meldete anschließend ein wechselhaftes
  Verhalten: teilweise besser als 0.21, aber schlechter als eine frühere
  Version; außerdem trat die Bewegung in die falsche Richtung weiterhin auf.
- **Version 0.23:** Die fest auf „BCF2000“ gefilterte MIDI-Eingangsquelle
  wurde durch eine auswählbare CoreMIDI-Quelle mit Aktualisieren-Schaltfläche
  ersetzt.
- **Version 0.24:** Ergänzt **Hide Velocity Fader** im App-Menü und den
  Kurzbefehl **⌘H**. Das Fenster wird nur auf ausdrücklichen Wunsch verborgen;
  die MIDI-Verarbeitung läuft dabei weiter.

## Aktueller Stand der App

Version 0.24:

- lässt jede verfügbare CoreMIDI-Eingangsquelle auswählen, statt ausschließlich
  nach dem Namen „BCF2000“ zu filtern; die Geräteliste lässt sich aktualisieren;
- kann per App-Menü oder ⌘H verborgen werden, ohne die MIDI-Verarbeitung zu
  stoppen;
- behält Kanal 1 und CC 85 als Standardwerte bei, Kanal und CC bleiben frei
  wählbar;
- liest Logic’ aktuellen Velocity-Wert nicht zurück;
- verwendet den von Logic bereitgestellten Accessibility-Minimum-/Maximum-
  Bereich nur zur Umrechnung von MIDI-CC in den Slider-Wertebereich;
- begrenzt CC 0 und 1 auf Velocity 1; CC 127 wird auf Velocity 127 abgebildet;
- ignoriert den ersten CC-Wert nach dem Start als Ausgangsposition und sendet
  erst bei einer anschließenden Änderung;
- sendet danach jeden CC-Wert einzeln und in Reihenfolge;
- zeigt höchstens den letzten empfangenen CC und den letzten Schreibauftrag,
  aber keine Verlaufshistorie.

Ein erfolgreicher Accessibility-Aufruf bestätigt nur, dass macOS den
Schreibauftrag angenommen hat. Er bestätigt nicht, dass Logic den Wert sofort
oder überhaupt wie erwartet umgesetzt hat.

## Ergebnis und Schlussfolgerung

Die Accessibility-Steuerung des Logic-Velocity-Reglers war in den Tests nicht
zuverlässig genug. Die sichtbaren Probleme – unvollständige Extremwerte,
Verzögerung und zeitweilige Gegenbewegung – wurden nicht stabil behoben. Die
genaue Ursache ist nicht abschließend festgestellt; die verzögerte
Accessibility-Verarbeitung und die Verarbeitung schnell aufeinanderfolgender
CC-Werte waren plausible, aber nicht abschließend bewiesene Ursachen.

Die dokumentierten nativen Logic-Wege bieten keine bestätigte Möglichkeit, mit
einem eingehenden CC-Fader kontinuierlich die gespeicherte Velocity
ausgewählter Noten zu ändern:

- Controller-Zuweisungen steuern Logic-Parameter.
- MIDI Transform bearbeitet ausgewählte MIDI-Events als separaten Vorgang.
- Velocity Processor und Scripter verarbeiten eingehende MIDI-Noten für die
  Wiedergabe; sie ändern nicht die gespeicherten Notenwerte im Piano Roll.

Der Nutzer entschied, den Accessibility-Prototyp nicht weiter auszubauen. Die
Steuerungspräzision wurde nicht weiter verbessert; der Nutzer kam mit dem
Fader dennoch zurecht und bat darum, die MIDI-Eingangsquelle für die
Weitergabe an Kommilitonen auswählbar zu machen. Version 0.23 ergänzt diese
Auswahl. Die Velocity-Steuerung ist weiterhin **nicht als zuverlässig gelöst**
anzusehen.

## Verwendete Apple-Dokumentation

- [Controller Assignments overview](https://support.apple.com/guide/logicpro/controller-assignments-overview-ctls71c31487/10.7/mac/11.0)
- [Velocity im Piano Roll bearbeiten](https://support.apple.com/en-ca/guide/logicpro/lgcpa8fee137/mac)
- [MIDI Transform presets](https://support.apple.com/guide/logicpro/midi-transform-window-presets-lgcp215831be/mac)
- [Velocity Processor](https://support.apple.com/guide/logicpro/velocity-processor-overview-lgce332342da/mac)
