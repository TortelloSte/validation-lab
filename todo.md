# Validation Lab — Scopo, Stato Attuale e Prossimi Passi

## 1. Scopo del Progetto
Costruire un repository di validazione hardware (`validation-lab` su `TortelloSte/validation-lab`) che sia:
- **Credibile e riproducibile:** basato su snapshot, log e procedure verificabili, non su impressioni o stime a occhio.
- **Orientato alle azioni:** orientato a individuare colli di bottiglia, anomalie, discrepanze di configurazione o comportamenti di sistema e documentare eventuali soluzioni/workaround.
- **Confrontabile tra macchine e OS:** standardizzato tramite una struttura comune (`devices/`, `templates/`, `scripts/`) e un template uniforme (`DEVICE_REPORT_TEMPLATE.md`).

### Parco Macchine Previsto
1. **Desktop fisso (`ASRock B850 Steel Legend WiFi`, Ryzen 5 7500F, 16 GB DDR5 Kingston, 3x SSD NVMe + USB SSD, RTX 5060 Ti)** — in dual-boot:
   - **Windows** (`desktop-windows`)
   - **Arch Linux** (configurazione Linux sullo stesso hardware, utile per confronti diretti OS/driver/kernel/sospensione)
2. **Acer Nitro V16** (laptop gaming)
3. **MacBook Air (2019)**
4. **ThinkPad con Ubuntu**

---

## 2. Stato Attuale (Cosa è Già Stato Fatto)
- **Repository inizializzato e sincronizzato:** struttura base creata in `E:\validation-lab` (`README.md`, `scripts/baseline-test.sh`, `templates/DEVICE_REPORT_TEMPLATE.md`), rinominato il branch in `main`, collegato `origin` (`https://github.com/TortelloSte/validation-lab.git`) ed eseguito il primo push.
- **Primo dispositivo avviato (`devices/desktop-windows`):**
  - Creata la cartella dedicata e copiato `templates/DEVICE_REPORT_TEMPLATE.md` come `README.md`.
  - Generato lo snapshot statico (`baseline-win-20261217-194045`) con i file: `system.txt`, `bios.txt`, `board.txt`, `cpu.txt`, `ram.txt`, `disks.txt`, `gpu.txt`, `power-plan.txt` e `win-system-errors-7d.txt`.
  - Popolato `devices/desktop-windows/README.md` con specifiche hardware, BIOS AMI `4.43` (`2026-06-24`), Windows `10.0.26300.0`, piano energetico **Bilanciato**, nota sulla RAM a `5200 MT/s` vs `5600 MT/s` dichiarati e prime osservazioni sui log di sistema degli ultimi 7 giorni.
  - Eseguiti `git add`, `git commit` e `git push` su `origin/main` con working tree pulito.

---

## 3. Limite Attuale e Cosa Manca per una Validazione Completa
La raccolta fatta finora è una **fotografia statica** (hardware, firmware, piano energetico e log recenti). Non basta ancora per dire che una macchina è validata sotto sforzo.

Per rendere la validazione davvero solida serve aggiungere la **parte dinamica**:
- **Temperature e frequenze sotto carico:** rilevazione in idle, carico leggero e carico sostenuto (CPU e GPU) per verificare eventuali *thermal throttling* o cali di clock prolungati.
- **Consumi e limiti di potenza:** misurazione a muro o tramite sensori/telemetria nei diversi stati di carico.
- **Stabilità e comportamenti di sistema:** test di sospensione/riattivazione (*sleep/wake*), stabilità sotto carico prolungato e confronto diretto tra **Windows** e **Arch Linux** sullo stesso desktop.
- **Estensione agli altri dispositivi:** applicazione della stessa metodologia a **Arch Linux**, **Acer Nitro V16**, **MacBook Air (2019)** e **ThinkPad (Ubuntu)**, estendendo gli script (`scripts/`) per automatizzare e rendere ripetibili le raccolte.