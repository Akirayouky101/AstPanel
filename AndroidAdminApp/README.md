# ZG Amministratori - Android nativo

Progetto Kotlin / Jetpack Compose indipendente da [ZG Dipendenti](../AndroidApp/README.md).
Pacchetto `it.zgimpianti.amministratori`, nome e icona distinti, dati e sessioni
Android separati. Non utilizza WebView e non modifica il canale APK dei dipendenti.

## Stato della versione 0.3.1 (code 7)

La versione 0.3.1 e pubblicata nel canale amministratori con il consenso per
gli orari. E stata compilata da una copia isolata: Prodotti, Ordini fornitori e
Kit restano disattivati nella release e continuano in sviluppo nel codice locale.
Prima del prossimo rilascio incrementare versione e version code.

Nel menu locale le aree Magazzino e Commerciale sono state rimosse; questo
non modifica la versione gia pubblicata. Comunicazioni per annunci e Timbratura
ufficio non sono ancora disponibili nell'app.

Il rilascio degli impegni usa la migrazione
[admin-warehouse-reservation-release.sql](../migrations/admin-warehouse-reservation-release.sql):
per un kit in preparazione rimuove anche le righe del prodotto, senza movimenti
fisici. La migrazione va verificata e distribuita insieme ai client aggiornati;
non viene applicata automaticamente durante lo sviluppo.

### Richieste in sviluppo locale

La sezione mostra le richieste raggruppate per dipendente, con ricerca, filtri,
dettagli e approvazione o rifiuto con note. La decisione passa dall'API
amministratori, che verifica l'abilitazione a ogni richiesta e rifiuta modifiche
concorrenti; eventuali notifiche al dipendente restano affidate ai trigger
esistenti. Se la rilettura fallisce dopo il salvataggio, l'app conserva l'esito
e segnala il problema. Nessuna modifica viene distribuita automaticamente.

### Riepilogo cantieri in sviluppo locale

L'app mostra le lavorazioni madre non archiviate, con ricerca, filtri, indicatori
complessivi e dettaglio di persone, ore, interventi, materiali, costi e note.
La lettura passa dall'API amministratori e verifica l'abilitazione a ogni richiesta.
Il riepilogo non modifica le lavorazioni.

### Lavorazioni: funzioni parziali in sviluppo locale

Elenco, ricerca e filtri per stato e visibilita comprendono anche lavorazioni
senza scadenza e in standby. Il dettaglio mostra cliente, lavorazione madre,
orari, assegnatari diretti, multipli e di squadra e materiali associati
direttamente. Titolo, descrizione e
priorita sono modificabili con controllo concorrente; e possibile spostare una
lavorazione in standby o renderla nuovamente visibile, con conferma. E possibile
passare da uno stato attivo a un altro o completare la lavorazione: il
completamento usa l'identita dell'utente e i trigger esistenti, con avviso sui
possibili scarichi di magazzino. La riapertura di una lavorazione conclusa
non e disponibile nell'app. Le date sono modificabili quando non esistono
giornate dettagliate; gli orari e le ore stimate sono preservati. Dal calendario,
la creazione locale consente titolo, cliente, data, assegnatari multipli e,
in "Altri dettagli", descrizione, categoria, priorita, giornate con orari e
preventivi. Non aggiunge manualmente materiali ne seleziona una lavorazione madre.
Il salvataggio usa
una funzione transazionale con l'identita dell'utente: task, assegnazioni e
materiali sono salvati insieme. Una richiesta ripetuta con lo stesso identificativo
e gli stessi dati non crea duplicati; se la risposta manca, il modulo propone
di ripetere la richiesta. L'identificativo in attesa resta in memoria durante
la sessione, non sopravvive alla chiusura dell'app o alla fine della sessione: in quel caso verificare
l'elenco prima di creare nuovamente la lavorazione.

Prima della conferma dello stato completato l'app richiede la RPC autenticata
`task_work_admin_summary(p_task_id)` e mostra le ore effettive per persona,
giorno Europe/Rome e intervento, separate dagli orari pianificati, con totale
giornaliero netto e dettagli espandibili per dipendente. Per le sessioni aperte
e in pausa sono conteggiati solo gli intervalli delimitati da timestamp
registrati (anche l'inizio di una pausa); il totale resta parziale.
La visibilita di tutti i rientri non e garantita: il riepilogo non certifica
la completezza. Se la RPC non e disponibile o scade dopo 15 secondi compare un
errore; la conferma mantiene il comportamento esistente, inclusi gli eventuali
effetti sul magazzino. La RPC deve essere distribuita separatamente nel backend.
Dal calendario e dalla scheda, "Modifica dettagli" modifica solo titolo,
descrizione e priorita: non consente di impostare stato o avanzamento al 100%.

Dal dettaglio di una lavorazione aperta, "Programma rientro" risale alla
principale e propone gli assegnatari dell'intervento selezionato. Il modulo
usa data, eventuali orari, assegnatari e nota; mostra i materiali della
principale senza copiarli. Il salvataggio riutilizza la stessa funzione
transazionale e lascia aperta la principale. La funzione dipende dalla
migrazione gia prevista sotto e va verificata in ambiente isolato prima del
rilascio. Il calendario offre anche la scelta della lavorazione principale e
precompila la data selezionata.

L'API e riservata a titolare, tecnico e segreteria con accesso app abilitato.
La creazione non supporta ancora assegnazione a squadra; eliminazione e modifica successiva di giornate, assegnazioni e materiali
non sono ancora disponibili nell'app. Il collegamento dei preventivi non trasferisce
ancora i loro materiali e impegni alla lavorazione: non usare questa funzione in
produzione finche il trasferimento e la gestione delle quantita non sono verificati.
La migrazione locale
`migrations/admin-task-create.sql` richiede le migrazioni per accesso app,
wizard, assegnazioni e collegamento preventivi e lo schema dei componenti effettivamente in uso. Prima
del rilascio verificare in ambiente isolato schema, trigger di magazzino e push,
e provare l'interfaccia sul dispositivo. I test grafici mirati sono stati eseguiti su emulatore;
nessuna migrazione e applicata automaticamente.

### Calendario: funzioni parziali in sviluppo locale

Sono disponibili una griglia mensile navigabile e la consultazione delle lavorazioni per giorno, inclusi orari
giornalieri e assegnatari diretti, multipli e di squadra, e ricerca, inserimento ed eliminazione di blocchi e assenze,
per tutti o per dipendenti selezionati, anche con intervallo orario. L'API
verifica l'abilitazione a ogni richiesta e valida date, destinatari e orari.
Titolo, descrizione e priorita delle lavorazioni sono modificabili da titolare,
tecnico e segreteria con controllo delle modifiche concorrenti; date, giornate,
stato e assegnazioni non vengono alterati. La gestione completa delle lavorazioni
e il wizard del web non sono ancora implementati. Creazione e rientro dal
calendario richiedono l'API e la funzione transazionale descritte sopra.
La schermata Android e contrassegnata
come parziale; richiede le tabelle `giorni_bloccati` e le relative colonne
orario gia previste dal web. Nessuna migrazione e applicata automaticamente.

### Orari: funzioni parziali in sviluppo locale

Registro e riepiloghi per periodo usano la vista giornaliera delle timbrature,
inclusi i turni che attraversano la mezzanotte. Sono disponibili ricerca,
filtri e approvazione o rifiuto delle richieste in attesa, anche fuori dal
periodo visualizzato. L'API verifica l'abilitazione e il ruolo ufficio del web
(titolare, tecnico o segreteria) e rifiuta decisioni su dati modificati.
L'inserimento manuale richiede un motivo e usa gli stessi calcoli del web per
turni notturni e fuso di Roma. In caso di risposta interrotta, aggiornare il
registro prima di iniziare un nuovo inserimento per evitare duplicati.
Sono disponibili anche lo storico per timbratura e l'eliminazione con conferma
e controllo delle modifiche concorrenti. L'eliminazione rimuove anche lo storico
associato, come nel database del web.
La modifica delle timbrature richiede un motivo, verifica le versioni concorrenti
e registra le variazioni atomicamente con il salvataggio. Richiede la migrazione
[admin-attendance-edit.sql](../migrations/admin-attendance-edit.sql), dopo accesso
amministratori, intervalli, pause e tabella dello storico.
Lo stato live si aggiorna ogni 60 secondi mentre la schermata e attiva;
evidenzia assenze da calendario, turni aperti da verificare e aperture multiple.
E disponibile l'esportazione CSV del periodo applicato con i filtri correnti:
esclude le timbrature rifiutate e usa gli stessi calcoli notturni del web.
Il CSV del periodo e condivisibile con un'app scelta dall'utente, che deve
completare l'invio e scegliere i destinatari: non e un invio email automatico
ne viene confermata la consegna. Il file rimane nella cache privata fino alla
pulizia del sistema. Lo storico richiede la tabella `timbrature_modifiche`.
Occorrono le migrazioni delle timbrature e della vista giornaliera previste dal
web; i test grafici devono ancora essere eseguiti su dispositivo.

### Mezzi: funzioni parziali in sviluppo locale

Sono disponibili elenco e ricerca della flotta aziendale e a noleggio, utilizzi
e assegnazioni, completamento di assegnazioni attive con controllo concorrente,
modifica dello storico utilizzi, creazione e modifica dell'anagrafica dei mezzi,
registrazione delle manutenzioni, elenco e apertura dei documenti PDF, JPEG,
PNG, GIF e WebP (massimo 10 MB), consultazione di manutenzioni e scadenze.
I documenti aperti sono conservati nella cache privata fino alla pulizia del sistema.
Le modifiche non cambiano lo stato del mezzo e
rifiutano aggiornamenti concorrenti. In caso di risposta interrotta aggiornare
la flotta prima di ripetere una creazione. Le informazioni
sono protette dall'abilitazione app e dal ruolo ufficio del web.
Il caricamento e l'eliminazione dei file e l'eliminazione dei mezzi non sono ancora implementati.
Sono necessarie le tabelle e
viste mezzi gia previste dal web; test grafici e funzionamento su dati isolati
restano da verificare.

### Relazioni tecniche in sviluppo locale

Elenco, ricerca, creazione, modifica ed eliminazione delle relazioni e
dichiarazioni, con selezione o creazione di un cliente, dati del cliente
modificabili nel documento e controllo delle modifiche concorrenti.
La stampa usa il servizio Android, che permette anche di salvare in PDF:
il layout e diverso da quello web e non include il logo. I test grafici e
la stampa reale richiedono ancora verifica su dispositivo.

### Comunicazioni interne: integrazione locale

La schermata condivisa con l'app dipendenti permette di consultare conversazioni,
gestire bozze, inviare messaggi e aprire allegati. L'API
verifica l'abilitazione amministratori e inoltra le operazioni con l'identita
effettiva dell'utente, lasciando invariati i controlli di ruolo e le policy
esistenti. Il trasferimento divide i file in parti da 2 MB, fino a 10 MB.
La sezione e disponibile nel codice locale, ma non e pronta per il rilascio:
restano da verificare su ambiente isolato l'interfaccia, le notifiche reali e
il ciclo completo degli allegati, inclusa la conferma della pulizia su Storage.
Un errore o un'interruzione possono lasciare file temporanei; gli allegati aperti
sono conservati nella cache privata Android finche il sistema non la rimuove.

### Notifiche amministratori in sviluppo locale

Per compilare serve `app/google-services.json` dell'app Firebase Android
`it.zgimpianti.amministratori`, nello stesso progetto Firebase usato dai
dipendenti. Il file e escluso da Git. Sono implementate localmente le notifiche
per nuove richieste e comunicazioni interne: aprono la sezione dopo il controllo
dell'accesso. Le altre notifiche amministratori restano da realizzare.

Il dispositivo amministratori registra un token separato da quelli dei
dipendenti; la revoca dell'abilitazione rimuove i token e annulla i messaggi
non ancora spediti. Al logout l'app tenta la revoca e segnala esplicitamente
eventuali errori. Il dispatcher usa solo i dispositivi amministratori per
questo tipo di notifica, senza invii a web, iOS o app dipendenti.

Prima di una futura distribuzione occorrono il dispatcher aggiornato
`supabase/functions/unified-push`, quindi
[admin-app-request-push.sql](../migrations/admin-app-request-push.sql), dopo
le migrazioni push unificato, comunicazioni interne e accesso amministratori,
e infine il client/API aggiornati. Verificare insieme permessi, trigger e
destinatari in un ambiente isolato prima di abilitare l'invio; non applicare
questi aggiornamenti automaticamente in produzione. Le migrazioni successive
che riscrivono `push_job_valid` possono interrompere la catena dei controlli:
verificarla prima di ogni distribuzione; la migrazione amministratori si arresta
se rileva che il proprio controllo e stato sovrascritto.

### Magazzino in sviluppo locale

Ordini fornitori include elenco, filtri, riepilogo, creazione/modifica, offerte
del fornitore, destinazioni, sostituzione di articoli non ricevuti, ricezioni
parziali/complete, barcode/QR e seriali, stampa PDF e registro invii email.
Le quantita fisiche sono intere: il trigger attuale sincronizza la giacenza
con `quantita_disponibile`, che e intero; accettare decimali perderebbe unita.
Le ricezioni caricano solo la differenza cumulativa tramite i movimenti:
il trigger database aggiorna la giacenza, senza un secondo aggiornamento manuale.
Eliminazione con conferma, con o senza storno; lo storno rifiuta giacenze
insufficienti anziche azzerare silenziosamente. Richieste e ordini interni
collegati sono completati/riaperti nella stessa transazione.

Prima dell'eventuale distribuzione finale applicare
[admin-warehouse-orders.sql](../migrations/admin-warehouse-orders.sql), dopo le
migrazioni di accesso amministratori e lo schema Magazzino esistente.
La funzione e eseguibile solo da `service_role`, controlla nuovamente
attivazione e primo accesso, blocca le righe e rifiuta modifiche obsolete.
Le richieste di creazione hanno un identificativo per evitare duplicazioni
quando si ripete lo stesso salvataggio dopo un'interruzione.
Gli invii usano il servizio email esistente con il JWT dell'utente; un esito
incerto resta registrato come pendente e lo stesso identificativo non viene
reinviato automaticamente. Prima di un nuovo invio verificare il destinatario.
I test non inviano email reali e non applicano migrazioni in produzione.

Prodotti include catalogo e varianti/taglie, associazioni con prezzi e codici
dei fornitori, foto, fornitori e relativi loghi, ricerca anche tramite
barcode/QR, disponibilita e impegni, storico/grafico dei movimenti, carico e
scarico, carrello per carichi multipli atomici, eliminazione con conferma ed
etichette PDF con griglia/copie o PNG per singolo prodotto. Foto e loghi caricati
sono convertiti in JPEG. La creazione rapida del fornitore accetta un URL logo;
per caricare un'immagine usare il gestore loghi.
La migrazione richiesta e
[admin-warehouse-products.sql](../migrations/admin-warehouse-products.sql).
L'inserimento dei movimenti demanda l'aggiornamento della giacenza al trigger
esistente, anche nei carichi multipli: un errore annulla tutta la transazione.
Il grafico nativo non riproduce i tooltip al passaggio del mouse del web.

Kit include creazione/modifica, destinatari, impegni e disponibilita, aggiunta
prodotti e ordini interni, verifica dei codici, picking tramite barcode/QR,
preparazione, stato In consegna, consegna verificata, storico,
eliminazione/ripristino ed etichette con stampa Android PDF.
Dal kit, la creazione passa dal calendario: si sceglie un giorno e si apre il
modulo nativo con il kit conservato, titolo, cliente, priorita, date,
giornate/orari, pausa, dipendenti, preventivi, categoria e descrizione.
Il collegamento a una principale si effettua tramite il flusso di rientro.
Assegnazioni e preventivi collegati
sono salvati nella stessa transazione; non vengono creati doppi impegni sui
materiali gia prenotati dal kit.
Il nuovo ciclo condiviso richiede
[admin-warehouse-kit-lifecycle.sql](../migrations/admin-warehouse-kit-lifecycle.sql),
[admin-warehouse-kits.sql](../migrations/admin-warehouse-kits.sql) e
[admin-warehouse-reservation-release.sql](../migrations/admin-warehouse-reservation-release.sql),
insieme alle versioni aggiornate dei client web e dell'API. Prima di distribuirli,
fermare le scritture dei client, fare un backup e verificare permessi, trigger e
stato dei dati. Non riattivare i client finche tutti gli aggiornamenti non sono
installati e verificati. La migrazione del ciclo rifiuta l'installazione iniziale
se esistono kit `pronto` precedenti: vanno prima riconciliati manualmente.
Il ripristino delle vecchie funzioni e dei trigger richiede una procedura
specifica con riconciliazione dei movimenti, non la sola rimozione della migrazione.
I dipendenti selezionabili seguono gli stessi ruoli del web, anche se inattivi;
lo stato e la mancata notifica push sono indicati senza cambiare accessi o flag.
Le notifiche usano i trigger e la coda Firebase esistenti, con una sola voce
per destinatario attivo e nessun invio aggiuntivo dall'app. L'accodamento non
garantisce la consegna immediata: il servizio esistente ritenta gli invii.
Se l'accodamento fallisce, anche la creazione viene annullata; se l'invio
successivo fallisce, la lavorazione gia salvata non viene eliminata.
Disattivazione o indisponibilita delle notifiche producono un avviso esplicito.
Ripetere lo stesso identificativo restituisce il risultato salvato senza
duplicare lavorazione, assegnazioni o notifiche.

Il contenitore Magazzino distingue una scrittura fallita da una modifica gia
salvata con avvisi o aggiornamento dati non riuscito: la modale mostra
**Operazione completata con avvisi** e conserva l'esito della scrittura.
I controlli di accesso durante fotocamera/selettore file mantengono le bozze
nascondendole e bloccando le interazioni; revoca, logout e cambio password
obbligatorio eliminano invece i dati sensibili dalla schermata.

In preparazione le quantita sono impegnate, senza scaricare la giacenza.
Passando a In consegna (valore database `pronto`) si scarica una sola volta;
la conferma della consegna non scarica nuovamente. Un kit consegnato non puo
essere riaperto o eliminato. Riportare un kit In consegna in preparazione
reintegra i prodotti e ricrea gli impegni; eliminarlo li reintegra. Eliminare
un kit in preparazione libera gli impegni senza reintegro. Il ripristino
torna allo stato precedente e richiede disponibilita sufficiente; i vecchi kit
eliminati senza stato precedente e i movimenti ambigui richiedono
riconciliazione manuale. Non vengono corrette automaticamente giacenze storiche.
Gli ordini fornitori gia inviati non vengono modificati silenziosamente:
si riutilizzano solo bozze `da_ordinare`, segnalando gli ordini gia spediti.
Le quantita frazionarie degli ordini interni sono mostrate e rifiutate prima
di scrivere, mai arrotondate; la sorgente resta invariata.
La pagina amministratori web non acquisisce foto/firma/GPS alla consegna:
anche qui vengono visualizzati i dati GPS disponibili, senza nuove acquisizioni.

L'accesso dipende dal flag **App amministratori**, non dal ruolo del sito:
anche un dipendente attivo abilitato usa tutte le funzioni realizzate, incluse
creazione/modifica utenti e gestione delle abilitazioni di altri account.
Il flag si modifica dal web oppure da Utenti nell'app. Nessuno viene abilitato
automaticamente. Gli esterni senza credenziali devono prima essere convertiti
in un account con accesso; gli account sospesi/inattivi non possono entrare.
La gestione Verifiche dall'API amministratori usa lo stesso accesso completo,
con audit dell'operatore, senza allargare i permessi Verifiche del sito o
dell'app dipendenti. Il cambio password iniziale resta obbligatorio.

Grafica allineata a ZG Dipendenti: stessa palette stagionale, logo, tipografia,
schede bianche arrotondate, schermata di login e modali con intestazione scura.
Utenti, Clienti, Fornitori, prodotti associati e cambio password mantengono le
funzioni native; i moduli di modifica si aprono in modale con contenuti scorrevoli
e chiusura disabilitata durante il salvataggio.

L'intro usa gli stessi asset, animazioni e durata di 3,5 secondi dell'app
dipendenti, con la sola dicitura **ZG AMMINISTRATORI**. Si puo saltare toccando
lo schermo o con Indietro; non riparte al ritorno in primo piano o alla
ricreazione dell'Activity. Nome, icona, pacchetto e canale aggiornamenti restano
separati. Il controllo aggiornamenti usa la stessa modale centrata dei
dipendenti, con conferma di assenza aggiornamenti per 900 ms. Login non riuscito
e logout hanno modali dedicate, senza modificare le regole di accesso.

La modale **Abilitazione richiesta** invita a richiedere l'accesso all'ufficio.
Se il server risponde 404, precisa anche che il servizio di accesso non e ancora
disponibile: un errore di distribuzione non viene scambiato per un flag revocato.
Confermare la modale non concede accesso.

Implementati:

- Login con le credenziali Supabase esistenti, ripristino sessione e logout locale
  alla sola sessione di questa app.
- Cambio password, obbligatorio al primo accesso.
- Abilitazione esplicita **App amministratori** in
  [Gestione utenti web](../gestione-utenti.html): aprire un utente gia salvato.
- Controllo server di sessione, stato e flag prima di **ogni** operazione dell'API
  amministratori. Nessun utente e abilitato automaticamente.
- Controllo anche al ritorno in primo piano e ogni 30 secondi mentre l'app e visibile.
  Revoca e sospensione bloccano l'app e
  cancellano dalla memoria della schermata i dati degli utenti. Se il controllo
  non riesce per problemi di rete, l'accesso resta bloccato fino a una nuova verifica.
- Modulo **Anagrafica / Utenti**: elenco completo paginato lato server, ricerca,
  filtri ruolo/stato, dettaglio, creazione, modifica di anagrafica/email/ruolo/stato,
  telefono, reset password, eliminazione con conferma ed esportazione CSV tramite
  il selettore documenti Android.
- Modulo **Anagrafica / Clienti**: elenco completo, ricerca, filtri per tipo,
  statistiche e lavorazioni attive; creazione, modifica ed eliminazione.
  Sono supportati azienda, privato, condominio, associazione, comune,
  amministratore di condominio, scuola, struttura e luogo, con tutti i campi web,
  contatti, dati fiscali, note e riferimento preventivo interno.
- Collegamenti dei condomini agli amministratori, delle scuole/luoghi ai comuni
  e delle strutture alle aziende; selettori ricercabili e compilazione dei contatti
  o dei dati amministrativi. Sede operativa e legale/amministrativa separate,
  opzione stessa sede, coordinate anche nulle o zero.
- Mappa **nativa OpenStreetMap**, selezione del punto e trascinamento del marker.
  Ricerca indirizzi tramite Geocoder Android con scelta fra i risultati; verificare
  sempre civico e sigla della provincia. Se il dispositivo non ha un geocoder,
  il messaggio esplicito invita a usare mappa o coordinate, senza impedire
  l'inserimento manuale. Non sono necessarie chiavi Google Maps Android.
- Modulo **Anagrafica / Fornitori**: elenco completo, ricerca, filtri combinati
  categoria/stato, statistiche, creazione, modifica ed eliminazione; tutti i campi
  web, referente commerciale, email ordini, email ufficio, IBAN e giorni di consegna
  (anche zero). Logo JPEG/PNG/WebP fino a 2 MB, anteprima, sostituzione e rimozione.
  Prodotti associati attivi con codice/prezzo del fornitore, disponibilita,
  barcode, categoria e indicazione principale/secondario.
- Modulo **Magazzino / Impegni**: elenco completo paginato sul server, ricerca
  per nome/codice prodotto, filtri combinati per tipo (preventivo, lavorazione,
  kit) e stato (attivo, completato, annullato). Il filtro iniziale mostra gli attivi.
  Statistiche globali degli impegni attivi, provenienza e prodotti distinti.
  Gruppi espandibili per riferimento con componenti, codice, unita, quantita
  decimali, note, date e stato; collegamenti mancanti non bloccano l'elenco.
  Liberazione solo di impegni attivi, con conferma e aggiornamento condizionale
  sul server: una lavorazione che nel frattempo completa la prenotazione non
  viene sovrascritta. La liberazione aggiorna `stato` e `completed_at` nella
  stessa tabella del web, non altera giacenza fisica, kit o movimenti.
  Errori di lettura/salvataggio sono espliciti; un errore nella rilettura dopo
  una liberazione riuscita mantiene visibile l'esito senza ripetere la scrittura.
- Password temporanea mostrata alla creazione di un account o alla conversione
  di un esterno in utente con accesso. Conversione inversa con rimozione delle
  credenziali. Il servizio utenti e condiviso con il web, che mostra anch'esso la
  password in caso di conversione.
- Abilitazioni App amministratori e Verifiche salvate separatamente e subito.
  L'app non include un modulo Verifiche: ne gestisce solo l'abilitazione.
- Password dei moduli non salvate nello stato di ripristino Android; backup
  disabilitato e schermata protetta da acquisizioni di sistema.
- Dopo il cambio della propria password l'app rinnova il login: Supabase invalida
  la sessione precedente. Se il rinnovo non riesce, comunica che la password e
  stata aggiornata e richiede il login con quella nuova. Modificare le proprie
  credenziali dal modulo Utenti richiede invece un nuovo accesso esplicito.

**Non e ancora l'app completa.** I moduli mancanti di Operativo e Commerciale sono elencati con la dicitura
**Da realizzare**, non sono pulsanti che aprono il sito e non contengono dati finti.
I moduli Prodotti, Ordini fornitori e Kit sono disponibili nel codice locale,
ma richiedono le nuove migrazioni e il backend aggiornato prima dell'uso su
un ambiente distribuito. Non sono presenti nell'APK pubblico 0.3.0.
iOS non e stato modificato. Le push per nuove richieste sono in sviluppo locale;
le altre notifiche amministratori non sono ancora implementate.

## Aggiornamenti amministratori

Il controllo e obbligatorio prima del login, una sola volta al nuovo avvio del
processo. Nessun controllo aggiuntivo al ritorno da un'altra app, alla rotazione,
durante l'uso o in background. I controlli periodici delle abilitazioni sono
indipendenti e rimangono attivi.

Il catalogo `android_app_releases` e il bucket `android-releases` esistenti sono
riutilizzati con una riga e un percorso esclusivi per
`it.zgimpianti.amministratori`. La release dei dipendenti non viene modificata.
Il download controlla SHA-256, dimensione, package, versione e firma rispetto
all'app installata. Android richiede il permesso "Installa app sconosciute" per
questa app e la conferma dell'installazione: non e un'installazione silenziosa.
Annullare o negare il permesso non consente di superare l'aggiornamento.
Errori di rete o canale non configurato mantengono il blocco e mostrano Riprova.

Non pubblicare durante lo sviluppo delle sezioni. Al rilascio unico finale,
incrementare prima `versionCode` e `versionName`, compilare con la stessa chiave
dell'APK installato e copiare il risultato nella directory concordata.
Quindi, dalla radice della repository, sostituire i segnaposto nel comando:

```sh
node --env-file=.env.local scripts/publish-admin-android-release.mjs \
  "$HOME/Desktop/Apk-Ast/Zg-Admin/ZG-Amministratori-VERSIONE-vCODICE-debug.apk"
```

Il file locale `.env.local`, gia ignorato da Git e Vercel, deve contenere
`SUPABASE_SECRET_KEY` con una chiave server valida del progetto. Non inserire
chiavi nel codice o in chat. In alternativa usare una variabile d'ambiente
gia configurata e omettere `--env-file`. Le chiavi mascherate restituite dalla
CLI Supabase non funzionano e il segreto Vercel sensibile non e scaricabile.

Lo script legge le versioni dal manifest APK, verifica la firma con `apksigner`,
impedisce downgrade e APK dipendenti, verifica il file remoto prima di attivare
la release e usa un aggiornamento condizionale per evitare sovrascritture
concorrenti. Sono necessari Java e Android build-tools sul computer di pubblicazione.
Usare sempre la stessa chiave di firma; questa anteprima mantiene la firma debug
della versione 0.1.0 e non e una release per Play Store.

La release grafica 0.2.1 (code 4) mantiene Anagrafica completa. Su emulatore
l'APK precedente 0.2.0 ha scaricato la nuova release dal canale reale; hash,
installazione sostitutiva, avvio del nuovo login e ritorno in primo piano senza
ripetere intro o aggiornamenti sono stati verificati.
Il canale dipendenti resta alla release 1.6.11 (code 19), senza modifiche.
La precedente 0.1.0 non ha un updater e richiede installazione manuale;
dalla 0.1.1 le release successive vengono scaricate dall'app.
**La release accesso completo 0.2.2 (code 5) e pubblicata nel canale amministratori.**
**La release Impegni 0.3.0 (code 6) e pubblicata e verificata nel catalogo pubblico**,
con lo stesso canale e la stessa firma delle precedenti.

## Attivazione del backend

La build locale **non** applica migrazioni ne distribuisce funzioni in produzione.
La migrazione App amministratori e il deploy mirato della pagina utenti e delle API
sono stati applicati al progetto GestioneLavorazioni. Il flag e pubblicato accanto
a Verifiche abilitate; nessun utente e stato abilitato automaticamente.
Il deploy ha mantenuto invariati tutti gli altri file del sito allora online.
Il successivo deploy Anagrafica ha aggiornato soltanto `api/admin-app.js`.
L'aggiornamento accesso tramite flag applica
[admin-app-access-by-grant.sql](../migrations/admin-app-access-by-grant.sql)
dopo la migrazione iniziale, e aggiorna solo `api/admin-app.js` e
`gestione-utenti.html`. Il ruolo web non viene modificato. Sul backend reale
sono stati verificati accesso di un dipendente abilitato, gestione dei due flag,
audit, revoca con lo stesso JWT, sospensione e auto-revoca, con soli account
temporanei rimossi al termine del collaudo.
Il deploy Impegni aggiorna soltanto `api/admin-app.js`, lasciando invariati gli
altri 376 sorgenti pubblicati. Non richiede migrazioni: usa
`impegni_magazzino` e le relazioni gia utilizzate dalla pagina web.
Il collaudo reale verifica l'elenco completo, liberazione API e da APK nativo,
quantita decimali, aumento della giacenza libera senza cambiare quella fisica
o creare movimenti, gestione di stati concorrenti e revoca in primo piano.
Prodotto, preventivo, impegni e account del collaudo sono temporanei e rimossi.
Il backend Anagrafica usa le stesse tabelle `clients`, `fornitori` e
`component_fornitori` del sito, senza nuove migrazioni. Tutte le operazioni
passano dal gate App amministratori; l'API valida i campi, attribuisce il creatore
al profilo autenticato e segnala eventuali vincoli che impediscono l'eliminazione.
Un logo caricato viene rimosso se il salvataggio del fornitore fallisce.
I loghi gia pubblicati non vengono cancellati automaticamente dallo storage,
per non rompere riferimenti esistenti.
Sono stati collaudati sul backend reale tutti i tipi cliente, i collegamenti,
le modifiche e cancellazioni, i loghi, le conversioni degli utenti, il reset
password e la revoca. Anche l'APK reale su emulatore ha verificato login,
cambio password con rinnovo della sessione, caricamento dei tre moduli e revoca
al ritorno in primo piano. Account, anagrafiche e loghi temporanei del collaudo
sono stati rimossi; nessun account reale e stato modificato.

Per riprodurre l'attivazione in un altro ambiente:

1. Applicare [add-admin-app-access.sql](../migrations/add-admin-app-access.sql)
   al progetto Supabase esistente. La migrazione e ripetibile e conserva le scelte.
   Protegge anche identita, ruolo e stato da aggiornamenti diretti dei client,
   coerentemente con la migrazione Verifiche gia presente.
2. Distribuire insieme [admin-app.js](../api/admin-app.js),
   [admin-users.js](../api/admin-users.js), i tre moduli
   [Ordini](../api/admin-warehouse-orders.js),
   [Prodotti](../api/admin-warehouse-products.js),
   [Kit](../api/admin-warehouse-kits.js), [vercel.json](../vercel.json) e la pagina
   [gestione-utenti.html](../gestione-utenti.html).
   I moduli Magazzino sono dipendenze del solo handler autorizzato:
   non vanno esposti come funzioni HTTP autonome o file JavaScript scaricabili.
3. Configurare lato Vercel `SUPABASE_SECRET_KEY`, gia richiesta dalla gestione
   utenti web. `SUPABASE_URL` e `SUPABASE_PUBLISHABLE_KEY` possono sovrascrivere
   i valori pubblici del progetto; nessuna chiave privilegiata entra nell'APK.
4. Per il controllo Verifiche e richiesta la migrazione esistente
   [add-verifiche-access.sql](../migrations/add-verifiche-access.sql).
   Un errore di questo controllo viene mostrato, senza simulare un'abilitazione.
5. Applicare [admin-app-access-by-grant.sql](../migrations/admin-app-access-by-grant.sql).
   Dal web, un amministratore attivo abilita **App amministratori** per un
   utente attivo gia salvato con credenziali, anche `dipendente`. Dopo il
   cambio password iniziale anche un utente abilitato puo gestire i flag
   di altri account. Revocare il proprio flag blocca anche la sessione corrente.
6. Verificare su ambiente distribuito login, creazione/modifica account,
   allegamenti fra Auth e profilo, conversioni esterno, revoca durante la sessione
   e persistenza delle modifiche sul web. I test locali non sostituiscono questo
   collaudo con il database e i trigger effettivamente installati.

Le API native usano un endpoint dedicato che controlla il flag prima delle
operazioni privilegiate. Non si aggiungono restrizioni globali alle tabelle
operative, che bloccherebbero anche sito e dipendenti. Il flag non revoca
le loro sessioni e non modifica le abilitazioni Verifiche.

Il servizio utenti sincronizza email e metadati con Auth. Se un aggiornamento
Auth fallisce, ripristina il profilo precedente; eventuali errori di ripristino
o eliminazione parziale sono espliciti e richiedono intervento amministrativo.
Auth e Postgres non condividono una transazione distribuita.

## Compilazione

Java 17 o superiore, Android SDK 36. Runtime minimo Android 8 (API 26).
Gli strumenti e le versioni delle librerie sono allineati al progetto dipendenti.

```sh
cd AndroidAdminApp
ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:assembleDebug
```

Il wrapper va avviato da questa directory, anche per evitare problemi col
carattere `:` nel percorso della repository.

APK: `../../ZG-Amministratori-Android-build/app/outputs/apk/debug/app-debug.apk`.
Le copie per installazione vengono salvate in `~/Desktop/Apk-Ast/Zg-Admin/`
con versione e version code nel nome.
Durante lo sviluppo attuale non vengono effettuate queste copie ne pubblicazioni;
l'APK generato per i test resta nella directory build esterna.
E una build debug di anteprima, non una release firmata per distribuzione finale.
Per cambiare ambiente modificare le costanti pubbliche in
[app/build.gradle.kts](app/build.gradle.kts).

## Test

Dalla radice della repository:

```sh
node --test tests/admin-app-access.test.mjs tests/admin-app-api.test.mjs tests/admin-app-web.test.mjs tests/admin-directory.test.mjs tests/admin-users-lifecycle.test.mjs tests/admin-apk-publishing.test.mjs
node --test tests/admin-app-appearance.test.mjs
node --test tests/admin-reservations.test.mjs
node --test tests/admin-warehouse-orders.test.mjs tests/admin-warehouse-products.test.mjs tests/admin-warehouse-kits.test.mjs
node --test tests/admin-warehouse-routing.test.mjs
```

I test SQL usano PGlite, come quelli Verifiche gia presenti. Il modulo puo essere
selezionato con la variabile `PGLITE_MODULE` secondo la convenzione esistente.

Da questa directory:

```sh
ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:testDebugUnitTest :app:lintDebug
ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:connectedDebugAndroidTest
```

L'ultimo comando richiede un emulatore o un dispositivo connesso. I test UI usano
un repository di prova in memoria, non credenziali o scritture in produzione.
Sono coperti anche intro, salto/ripristino, schermi compatti con testo grande,
modali, conferma logout e aggiornamenti senza controlli aggiuntivi.
Il test Node di aspetto verifica identita degli asset, intro e palette rispetto
al progetto dipendenti.
I test Impegni coprono paginazione oltre 1.000 record, relazioni, filtri,
statistiche, raggruppamenti, conferma/annullamento, blocco durante il salvataggio,
conflitti, errori di rete e rimozione dei dati alla revoca.
