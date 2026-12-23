# 🚀 Quick Start - Sistema Timbrature Ottimizzato

## Timbrature a intervalli (web, Android e iOS)

Il nuovo funzionamento non limita piu le timbrature a una per giorno:

- Ogni ingresso apre un intervallo; l'uscita lo chiude, anche nei giorni successivi.
- Dopo ogni uscita si puo registrare un altro ingresso, nello stesso giorno.
- La pausa si registra con **Inizio pausa e Fine pausa sullo stesso turno**, senza una seconda entrata.
  Una sola pausa per turno, agli orari scelti dal dipendente. Nessuna durata fissa viene sottratta.
  Prima dell'uscita e necessario terminare la pausa. La pausa non e un permesso.
- Esempi: 20:00-02:00 senza pausa = **6 ore**; 08:00-17:00 con pausa 12:00-12:30 = **8 ore e 30 minuti**.
- Un solo intervallo aperto per persona, protetto anche da accessi contemporanei.
- Date e orari di riferimento: **Europe/Rome**; la durata usa gli istanti reali, incluso il cambio dell'ora.
- Sul web gli orari delle timbrature e delle pause sono mostrati in formato **HH:MM**, senza secondi o frazioni, anche nei CSV e nei moduli di modifica. I timestamp salvati e i calcoli mantengono la precisione originale.
- I riepiloghi e i CSV conteggiano le ore nel giorno effettivo: 20:00-02:00 a fine mese = 4 ore nel mese di ingresso e 2 nel successivo.
- La ripartizione delle ore è calcolata automaticamente per dipendente e giorno: nei feriali, le ore nette tra le 06:00 e le 22:00 sono ordinarie fino a 8 ore; l'eccedenza è straordinaria. Il calcolo somma tutte le timbrature della giornata, quindi un turno 17:00-18:30 resta ordinario se non si supera il limite.
- Il sabato e la domenica sono conteggiati a parte come ore festive, senza mescolarli alle ordinarie o alle straordinarie feriali.
- La pausa effettivamente timbrata viene sottratta prima della ripartizione delle ore.
- Dopo 20 ore aperte viene mostrato un avviso, senza chiudere automaticamente il turno.
- Lo stato live amministrativo mostra il turno aperto piu recente, segnala quante aperture
  sono presenti e distingue i turni oltre 20 ore come "da verificare", senza dichiarare
  automaticamente la presenza attuale o mostrare migliaia di ore come lavoro in corso.
- Nell'inserimento e nella modifica manuale web, un'uscita con ora precedente all'ingresso
  passa automaticamente al giorno dopo se la data uscita e vuota o uguale a quella di ingresso.
  Esempio: ingresso 20:00, uscita 01:00 = 5 ore. Per turni piu lunghi indicare la data effettiva;
  una data uscita precedente all'ingresso o un intervallo nullo vengono rifiutati.
- In **Gestione Orari > Modifica** si possono correggere inizio e fine pausa anche sui
  turni nuovi. **Rimuovi pausa** elimina orari, timestamp e minuti della pausa, anche
  se era rimasta aperta o aveva solo una durata salvata. Salvare con un motivo obbligatorio:
  le ore vengono ricalcolate dal database senza sottrarre la pausa rimossa.
  Su un turno chiuso una pausa presente deve avere sia inizio sia fine.
- L'eliminazione richiede una conferma dedicata con dipendente, data e orari salvati.
  Annulla o Esc torna alla modifica; durante l'eliminazione i pulsanti sono bloccati.
  Un errore resta visibile nella conferma e non viene mostrato come eliminazione riuscita.
- Lo stato live amministrativo e la timbratura ufficio leggono le assenze attive da
  `giorni_bloccati`, con gli stessi tipi e destinatari di Android: Mutua/Malattia,
  Ferie, Permesso, Aspettativa e Maternita. Lo stato del calendario ha precedenza,
  senza creare timbrature o modificare quelle esistenti. Eventuali turni aperti sono
  segnalati come da verificare; in ufficio si possono ancora terminare pausa e turno.
  Durante un'assenza non si apre un nuovo turno. Gli errori di lettura non vengono
  presentati come assenza di eventi. La pagina ufficio aggiorna lo stato ogni minuto
  e al ritorno sulla scheda; ricontrolla il calendario anche prima dell'ingresso.
- La pagina ufficio dispone di una barra superiore con accesso alle notifiche,
  azioni di timbratura e storico separati, affiancati su desktop e impilati su mobile.
- Il web ripartisce le ore per data effettiva: 06:00-22:00 è fascia diurna feriale
  (prime 8 ore ordinarie, poi straordinario); 22:00-06:00 è notturno. Un turno
  notturno viene diviso a mezzanotte: per esempio, domenica 22:00-00:00 è notturno
  festivo e lunedì 00:00-06:00 è notturno del lunedì. Sabato e domenica sono esposti
  separatamente come festivi; il notturno festivo è un dettaglio incluso nelle ore
  festive, non si somma una seconda volta. La pausa effettiva viene sottratta, anche
  quando attraversa una fascia o la mezzanotte.
- Le fasce sono calcolate dagli orari, non dal tipo selezionato sulla timbratura.
  I riepiloghi personale e amministrativo mostrano ore ordinarie, straordinarie,
  festive e notturne; CSV, stampe e PDF riportano la ripartizione senza applicare
  maggiorazioni economiche. I turni versione 2 rispettano giorno e mese effettivi;
  quelli storici conservano l'attribuzione originale al giorno di ingresso.
- Se una pausa storica ha soltanto minuti ma nessun orario, oppure il turno/la pausa
  sono ancora aperti, le ore coinvolte risultano **da verificare**: non viene
  inventata una distribuzione fra ore diurne e notturne.

### Attivazione e compatibilita

1. Fare un backup del database e applicare [add-attendance-intervals.sql](migrations/add-attendance-intervals.sql)
   **dopo** le precedenti migrazioni timbrature/pausa/straordinario e, se presente, il sistema push unificato.
2. Applicare quindi [add-manual-attendance-breaks.sql](migrations/add-manual-attendance-breaks.sql).
   Registra gli istanti reali della pausa, valida le transizioni e sottrae la pausa effettiva
   anche dai riepiloghi giornalieri, notturni e a cavallo del mese. Non cambia lo storico chiuso.
   Controllare i turni gia aperti. La migrazione conserva anche eventuali aperture multiple
   precedenti, senza chiuderle, rifiutarle o cancellarle. Sul web si puo selezionare il turno
   da chiudere; un nuovo ingresso resta bloccato finche esiste un turno aperto.
   Gli intervalli nuovi hanno anche un indice univoco a protezione delle aperture simultanee:
   ```sql
   SELECT user_id, array_agg(id ORDER BY data, ora_ingresso) AS turni_aperti
   FROM public.timbrature
   WHERE ora_ingresso IS NOT NULL AND ora_uscita IS NULL AND stato <> 'rejected'
   GROUP BY user_id HAVING count(*) > 1;
   ```
3. Distribuire il web con [attendance-utils.js](attendance-utils.js), quindi pubblicare la nuova
   app Android e infine le app iOS. Non distribuire i client nuovi prima della migrazione.
   I client precedenti che suggeriscono uscita e nuovo ingresso per la pausa vanno aggiornati:
   non distinguono la pausa da due turni separati. Anche la timbratura ufficio iOS usa inizio/fine pausa.
4. Collaudare con un account di prova: turno notturno, pausa, rientro, doppio tocco/dispositivo,
   fine mese e correzione di un'uscita dimenticata con **data uscita** esplicita.
   Non riapplicare successivamente le vecchie migrazioni di calcolo pausa/straordinario.

Le righe storiche chiuse restano `calcolo_versione = 1`: conservano ore e pause salvate,
anche se si modifica solo una nota o l'approvazione. Le righe nuove usano la versione 2.
Le pause gia aperte prima dell'aggiornamento possono ancora essere terminate; sui turni
storici modificati si sottrae solo la pausa esplicita salvata, mai il default del profilo.
Gli intervalli storici non vengono ripartiti retroattivamente su altre date.

Il timer mostra il turno corrente; il totale giornaliero/mensile somma gli intervalli chiusi.
Sul web il totale di oggi include anche la parte gia trascorsa del turno aperto.
`timbrature_giornaliere` e una vista con `security_invoker`: riusa i permessi/RLS delle
tabelle esistenti, senza concedere visibilita aggiuntiva. Non va usata per modificare le righe:
le scritture continuano su `timbrature` tramite l'ID del turno originale.

### Confronto e allineamento giornate

Nella bozza web il confronto mostra le timbrature del mese o di una giornata,
anche per tutti i dipendenti, senza applicare i filtri dipendente e tipo. Le
differenze non dimostrano un errore e non includono le assenze del calendario.
Nella versione locale in preparazione l'allineamento giornaliero crea una
proposta con motivo, nome del campione e turni prima e dopo. Gli orari originali
rimangono validi fino all'accettazione del destinatario; puo anche chiedere
revisione. I turni a cavallo di piu giorni sono trattati per intero. Eventi,
turni aperti, non approvati, storici o sovrapposti richiedono correzione manuale.
Le note e la posizione del campione non vengono copiate.

Per il riallineamento giornaliero il confronto segnala un precedente
allineamento allo stesso campione e le proposte giornaliere ancora aperte.
L'ufficio deve confermare esplicitamente il reinvio; una proposta aperta viene
sostituita atomicamente e la nuova richiede una nuova accettazione. Se gli
orari sono cambiati dopo la proposta, aggiornare il confronto e inviarne una
nuova: non si puo accettare una proposta con dati precedenti non piu validi.
Il pulsante **Aggiorna confronto** ricarica i dati senza interrompere
automaticamente le operazioni in corso. Questa funzione richiede la migrazione
[attendance-replace-day-alignment.sql](migrations/attendance-replace-day-alignment.sql),
ancora da applicare prima della pubblicazione web.

All'accettazione la sostituzione e atomica; righe precedenti, storico e nuove
righe sono conservati in `attendance_alignment_audit`. Conflitti o errori
bloccano l'applicazione. Le migrazioni
[attendance-proposals.sql](migrations/attendance-proposals.sql) e
[attendance-alignment-consent.sql](migrations/attendance-alignment-consent.sql),
[attendance-month-alignment-consent.sql](migrations/attendance-month-alignment-consent.sql) e
[attendance-admin-consent.sql](migrations/attendance-admin-consent.sql) e
[attendance-legacy-history.sql](migrations/attendance-legacy-history.sql)
sono state applicate in produzione insieme alla protezione dei profili e
delle timbrature. Il collaudo con account e dispositivi reali resta necessario.
La protezione locale dei profili blocca le scritture dirette non privilegiate:
La creazione rapida nelle lavorazioni usa l'API amministrativa autorizzata e
richiede l'email; crea un profilo senza credenziali, come prima. L'accesso puo essere attivato
successivamente nella gestione utenti. Prima del rilascio verificare anche
gli altri percorsi precedenti e il primo accesso con i client effettivi.
La protezione locale assegna la versione del turno sul server dopo i trigger di
calcolo e limita al flusso di consenso la scrittura di timbrature, proposte e
storico, anche rispetto ai privilegi predefiniti del service role. Prima del
rilascio sono stati verificati l'ordine dei trigger, il proprietario delle
funzioni e i privilegi nel database di destinazione. La sequenza e stata
provata con rollback prima dell'applicazione definitiva.

Anche inserimenti manuali, eliminazioni e decisioni sulle timbrature in attesa
sono proposte: gli orari e lo stato restano invariati fino all'accettazione.
Il dipendente puo rifiutare indicando obbligatoriamente il motivo; l'ufficio
puo inviare una nuova proposta oppure mantenere il turno e chiudere la pratica.
Gli esiti sono notificati singolarmente agli utenti autorizzati dell'ufficio;
la chiusura con mantenimento avvisa il dipendente. L'eliminazione accettata
conserva un'istantanea del turno e dello storico associato negli eventi.
Nelle modifiche locali, l'avviso di accettazione per l'ufficio mostra i turni
precedenti e quelli effettivamente accettati, con l'eventuale campione.
Le app dipendenti distinguono l'orario precedente da quello proposto o approvato
e permettono di espandere la cronologia della proposta.
La vecchia app amministratori deve essere aggiornata: le richieste di modifica
inviate da versioni non compatibili sono respinte prima di creare una proposta.
La cronologia mobile mostra anche lo storico precedente disponibile, senza
generare avvisi retroattivi. Per i turni eliminati o sostituiti dopo il
consenso conserva lo storico nell'istantanea associata alla proposta.
La cronologia dell'ufficio e filtrabile per mese e dipendente ed esportabile
in PDF; l'esportazione CSV ufficiale richiede Segreteria o Tecnico. Chi puo
leggere i dati puo comunque ricostruire autonomamente un file modificabile.

Il percorso **Allinea il mese** consente di scegliere un campione e uno o piu
dipendenti, abbinare i singoli turni e mantenere quelli non abbinati. Aprendo
una giornata si sceglie un destinatario alla volta e si confrontano gli orari
attuali con quelli proposti. Si conferma separatamente ogni proposta: solo le
giornate confermate sono incluse nel riepilogo. Le proposte pronte non sono
ancora salvate; le timbrature con orari e pause gia uguali sono indicate come
gia allineate.
L'invio mensile crea una proposta distinta per ogni destinatario; ogni persona
puo accettarla o chiedere revisione senza modificare gli orari degli altri. I
turni esistenti non abbinati restano invariati. Se si propongono turni nuovi per
il campione, anche il campione riceve una proposta; i destinatari che dipendono
da quei turni devono attendere la sua accettazione. Se il campione chiede
revisione o l'ufficio annulla la sua proposta, l'ufficio deve rivedere e
reinviare anche le proposte dipendenti. Le vecchie funzioni immediate non
devono essere utilizzate. Le modifiche, incluso il nome del campione e gli
orari prima e dopo, sono visibili nella sezione dipendente e all'apertura.

In sviluppo, la migrazione `migrations/attendance-month-shift-consent.sql` e
le app aggiornate presentano ogni turno mensile in una card separata: il
dipendente puo accettarlo o rifiutarlo con motivo indipendentemente dagli
altri, anche per proposte mensili gia inviate. Ogni decisione aggiorna la
revisione della pratica; una decisione non aggiornata deve essere ripetuta
dopo il caricamento dei dati. I turni del destinatario collegati a un nuovo
turno del campione richiedono l'accettazione di quel turno specifico.
Gli avvisi dell'ufficio riportano i valori del singolo turno accettato.
La pratica rimane in sospeso finche tutti i turni hanno una risposta; le
decisioni gia accettate restano valide anche se altri turni sono rifiutati.
Gli allineamenti giornalieri mantengono invece il consenso sull'intera
giornata. La migrazione non va applicata separatamente dalle app compatibili:
i client precedenti non possono decidere proposte mensili con piu turni.
Queste modifiche sono locali e non risultano pubblicate.

I promemoria locali Android e quelli push unificati non impongono piu ingressi o pause
a orari fissi. Resta soltanto il promemoria dopo 8 ore dall'ingresso del turno aperto,
anche oltre mezzanotte e nel fine settimana: non chiude il turno e non impone un limite.

### Verifiche di sviluppo

I filtri web usano un calendario intervallo unico con selezione inizio/fine e conferma
"Applica periodo". Le scorciatoie Oggi, Questa settimana, Questo mese e Mese scorso
mantengono i filtri dipendente/tipo; Reset filtri torna al mese corrente e azzera gli altri
filtri. I confini del mese e della settimana usano date di calendario nel fuso Europe/Rome.

```sh
node --test tests/attendance.test.mjs tests/attendance-ios.test.mjs tests/attendance-calendar.test.mjs
cd AndroidApp
./gradlew :app:testDebugUnitTest \
  --tests it.zgimpianti.dipendenti.EmployeePresentationTest \
  --tests it.zgimpianti.dipendenti.ClockReminderScheduleTest
```

Il secondo test Node richiede Swift. I test SQL [schema](tests/attendance-schema.sql) e
[asserzioni](tests/attendance-intervals.sql) si eseguono esclusivamente in un database
PostgreSQL vuoto e isolato, applicando fra i due entrambe le migrazioni nell'ordine indicato;
eseguire anche [le asserzioni pausa](tests/attendance-breaks.sql). Non usare la produzione per i test.
Le build locali e i test sintetici non sostituiscono il collaudo con account autorizzati
e la pubblicazione delle app firmate.

---

Le istruzioni seguenti documentano il setup originale di costi/interfaccia; per le regole
di timbratura e l'ordine di migrazione fa fede la sezione precedente.

## ⚡ 3 Passi per Iniziare

### 1️⃣ Esegui Migration Database (2 minuti)

```sql
-- Vai su Supabase → SQL Editor → New Query
-- Copia e incolla questo:

-- Aggiungi campo costo_orario
ALTER TABLE users 
ADD COLUMN IF NOT EXISTS costo_orario DECIMAL(10,2) DEFAULT 0;

-- Crea indice per performance
CREATE INDEX IF NOT EXISTS idx_users_costo_orario 
ON users(costo_orario);

-- Imposta costi orari per i tuoi utenti
UPDATE users SET costo_orario = 25.00 WHERE ruolo = 'dipendente';
UPDATE users SET costo_orario = 35.00 WHERE ruolo = 'amministratore';

-- OPPURE per un utente specifico:
UPDATE users SET costo_orario = 30.00 WHERE email = 'tua@email.com';
```

### 2️⃣ Apri Interfaccia Dipendente

Vai su: `orari-dipendente.html`

### 3️⃣ Inizia a Usare! 🎉

---

## 📱 Come Usare il Nuovo Sistema

### Timbrare Ingresso
1. Clicca **"Timbra Ingresso"**
2. Accetta permessi GPS (opzionale)
3. Accetta permessi notifiche (opzionale)
4. ✅ Timer parte automaticamente!

### Durante la Giornata
- **Timer live** si aggiorna ogni secondo: `0:05:23` → `0:05:24` → ...
- **"Guadagno Oggi"** mostra quanto stai guadagnando in tempo reale: `€12.50` → `€12.51` → ...
- Tutto in **tempo reale**! Nessun refresh necessario.

### Timbrare Uscita
1. Clicca **"Timbra Uscita"**
2. ✅ Timer si ferma
3. Ore totali e guadagno giornaliero salvati

### Notifiche Automatiche
- Dopo **8 ore** di lavoro ricevi notifica: *"⏰ Straordinario!"*
- Funziona anche con tab in background

---

## 📊 Cosa Vedi nell'Interfaccia

### Card "Oggi" (Verde)
```
📥 Ingresso:        09:00
📤 Uscita:          --:--
⏱️ Ore Lavorate:    8h 45m 30s
💰 Guadagno Oggi:   €218.75
```

### Card "Sessione Attiva" (Timer Live)
```
🕐 Ingresso ore: 09:00
⏱️ Ore lavorate: 8:45:30    ← Si aggiorna ogni secondo!
```

### Card "Mese Corrente" (Viola)
```
📊 Ore Ordinarie:      160h
🕐 Ore Straordinarie:  12h
🎉 Ore Festive:        0h
🌙 Ore Notturne:       0h
🏖️ Permessi/Ferie:     2 giorni
📈 Totale Ore:         172h
💰 Guadagno Mese:      €4,300.00    ← NUOVO!
```
Le ore notturne festive sono già comprese nelle ore festive; non vanno sommate di nuovo.

---

## 🎯 Differenze dal Sistema Vecchio

### ❌ Prima (Lento)
- Timer aggiornato ogni **60 secondi**
- Nessun calcolo guadagni
- Nessuna notifica
- Ogni caricamento = query database
- GPS ripetuto ovunque

### ✅ Adesso (Veloce!)
- Timer aggiornato ogni **1 secondo** (60x più veloce!)
- Guadagno **in tempo reale** + mensile
- Notifiche dopo 8 ore
- **Cache 5 minuti** = meno query
- GPS centralizzato

---

## 💡 Tips & Tricks

### Vedere la Cache
1. F12 (DevTools)
2. Application → Local Storage
3. Cerca `timbrature_cache`
4. Vedi i dati salvati per 5 minuti

### Vedere i Log
Console mostra tutto:
```
⏰ [INIT] Avvio caricamento dati...
📦 Cache hit for today_...
✅ [GPS] Posizione ottenuta: 45.464, 9.190
⏱️ Timer avviato - aggiornamento ogni secondo
```

### Impostare Costo Orario
```sql
-- Controlla il tuo attuale
SELECT costo_orario FROM users WHERE email = 'tua@email.com';

-- Modifica
UPDATE users SET costo_orario = 28.50 WHERE email = 'tua@email.com';
```

### Forzare Refresh Cache
Se i dati sembrano vecchi:
```javascript
// Console browser (F12)
localStorage.removeItem('timbrature_cache');
location.reload();
```

---

## 🐛 Problemi Comuni

### "Guadagno Oggi" mostra sempre €0.00
**Causa:** `costo_orario` non impostato  
**Fix:**
```sql
UPDATE users SET costo_orario = 25.00 WHERE id = 'TUO_USER_ID';
```

### Timer non si aggiorna
**Causa:** JavaScript non caricato  
**Fix:** 
1. F12 → Console
2. Cerca errori rossi
3. Verifica che `timbrature-service.js` sia nella stessa cartella
4. Ricarica con Ctrl+F5 (hard refresh)

### GPS non funziona
**Causa:** Permessi negati o no HTTPS  
**Fix:** 
- Clicca icona lucchetto browser → Permessi → Posizione → Consenti
- GPS è **opzionale** - timbratura funziona senza!

### Notifiche non arrivano
**Causa:** Permessi browser  
**Fix:**
- Chrome: Impostazioni → Privacy → Notifiche → Aggiungi sito
- Firefox: Preferenze → Privacy → Permessi → Notifiche

---

## 🔒 Privacy & Sicurezza

### Cosa viene salvato
- ✅ Ore lavorate
- ✅ Costo orario (visibile solo a te e admin)
- ✅ Posizione GPS (se accetti)
- ✅ Cache nel TUO browser (non condivisa)

### Cosa NON viene condiviso
- ❌ Guadagno giornaliero (solo tuo)
- ❌ GPS preciso ad altri dipendenti
- ❌ Cache tra dispositivi diversi

---

## 📞 Supporto

### Documenti Utili
- 📖 `TIMBRATURE-OPTIMIZATION.md` - Documentazione completa
- ✅ `TEST-CHECKLIST-TIMBRATURE.md` - Checklist testing

### In Caso di Problemi
1. Controlla Console (F12) per errori
2. Verifica migration database eseguita
3. Testa cache: `localStorage.getItem('timbrature_cache')`
4. Contatta amministratore sistema

---

## 🎉 Enjoy!

Il nuovo sistema è **60x più veloce** e mostra i tuoi guadagni **in tempo reale**!

**Domande?** Controlla la documentazione completa in `TIMBRATURE-OPTIMIZATION.md`
