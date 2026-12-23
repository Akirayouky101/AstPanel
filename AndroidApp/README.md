# ZG Dipendenti Android

App Android nativa separata dalla PWA, realizzata con Kotlin e Jetpack Compose. Autenticazione e profilo dipendente riusano Supabase e gli account già presenti.

## Avvio

- Aprire `AndroidApp` in Android Studio e attendere la sincronizzazione Gradle.
- Android SDK 36 richiesto per compilare; Java 17 o superiore.
- Eseguire `app` su un dispositivo o emulatore Android 8.0 (API 26) o superiore.
- Da terminale: `ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:assembleDebug`.
- APK debug: `../../ZG-Dipendenti-Android-build/app/outputs/apk/debug/app-debug.apk`.

## Lavori

L'elenco mostra cliente, stato e prossimo orario programmato; ricerca, filtro e
posizione restano invariati quando si chiude il dettaglio. La scheda raccoglie
giornate, assegnatari, note e interventi collegati, distinguendo rientri e
manutenzioni quando il tipo è disponibile. Eventuali errori di caricamento dello
storico sono mostrati con l'azione di riprova.

## Ore effettive per lavorazione

Nel dettaglio lavorazione, **Le mie ore effettive** usa esclusivamente le RPC
`task_work_my_state` e `task_work_action` del contratto locale
`migrations/task-work-clock.sql`. Non altera presenza, pianificazione,
avanzamento o magazzino. Somma le sessioni personali sottraendo le pause;
il contatore locale è indicativo e lo stato viene riletto all'apertura/rientro
in primo piano e con **Aggiorna stato dal server**.
Il timer si ancora a `server_now` e all'orologio monotono Android, non all'ora
modificabile del dispositivo; ogni lettura server corregge la deriva.
Il totale delle sessioni concluse è distinto dal totale non definitivo che
include la sessione aperta. Senza `server_now` valido non si abilitano azioni.

Prima dell'invio salva su disco UUID, lavorazione e azione, separati per account.
Un errore ambiguo mantiene l'esito non confermato, blocca nuove azioni e permette una
riprova con lo stesso UUID anche dopo riavvio (aprire un dettaglio lavorazione).
Non cancellare i dati dell'app in presenza di richieste da confermare.
La chiusura del dettaglio non cancella una richiesta. Terminare una sessione
non completa la lavorazione.

I pulsanti sono **Inizia lavorazione**, **Metti in pausa**, **Riprendi lavorazione**
e **Termina lavorazione**: quest'ultimo termina solo la sessione personale.
Un rifiuto database definitivo sulla prima chiamata rimuove la richiesta pendente
e mostra l'azione come non eseguita, richiedendo una rilettura dello stato.
Sono riconosciute soltanto risposte strutturate PostgREST della RPC di azione con
SQLSTATE, messaggio esatto del contratto locale e stato HTTP coerenti
(`42501`/403, `22023`/400, `23505`/409). Errori generici HTTP, rete, autenticazione,
parsing, lettura stato e risposte sconosciute non dimostrano un rollback.
Se esiste già un tentativo non confermato (anche dopo riavvio), un rifiuto della
riprova non prova che il primo tentativo non sia stato applicato: il diario
conserva quindi lo stesso UUID e spiega che serve una conferma o assistenza.
Una ricevuta valida della RPC (lavorazione/azione corrispondenti, UUID sessione e
timestamp validi; per l'inizio UUID sessione uguale alla richiesta) risolve invece
l'incertezza: il diario viene rimosso con scrittura sincrona verificata **prima**
di rileggere lo stato. Se l'assegnazione è stata revocata e la lettura fallisce,
la UI segnala timbratura confermata ma mantiene i comandi disabilitati finché
un aggiornamento dello stato non riesce. Timeout, ricevute malformate ed errori
di scrittura non liberano il diario.

La migrazione SQL è sperimentale: nessuna installazione o verifica sul backend
reale è stata eseguita. RPC assenti, non autorizzate o risposte non valide
lasciano i controlli disabilitati con messaggio esplicito, senza conferme simulate.

Stato, avanzamento e chiusura lavorazione sono di sola lettura per il dipendente.
Il salvataggio dettagli invia soltanto note e orari pianificati (comportamento
preesistente degli orari preservato); firma e PDF non impostano stato o 100%.
La firma resta disponibile solo sulle lavorazioni già completate, come prima.
La generazione/upload PDF è ancora best-effort: una firma può essere salvata
senza PDF se l'upload fallisce; questa gestione preesistente non è stata cambiata.
La restrizione dei campi lato server resta da verificare separatamente.

Test strumentali isolati: `TaskWorkClockExperienceTest` inietta soltanto un
`WorkClock` simulato (nessun client Supabase, credenziale o chiamata al backend).
Copre pausa ripristinata, doppio tocco durante invio sospeso, errore esplicito,
riprova con UUID invariato e rifiuto definitivo con refresh obbligatorio.
Con emulatore disponibile, dalla cartella `AndroidApp`:
`ANDROID_SERIAL=emulator-5554 ./gradlew --offline :app:connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=it.zgimpianti.dipendenti.TaskWorkClockExperienceTest`.

## Protezione annunci

Le migrazioni `communications-anonymous-access.sql`,
`communications-recipient-access.sql` e `communications-storage-write-access.sql`
bloccano l'accesso anonimo agli annunci, limitano la lettura ai destinatari e
riservano la gestione agli utenti ufficio attivi. I dipendenti possono aggiornare
solo il proprio stato di lettura, archivio, eliminazione e risposta al sondaggio.
Gli allegati sono ancora serviti da un bucket pubblico: chi conosce il loro URL
puo aprirli senza login. Rendere il bucket privato richiede prima aggiornamenti
coordinati del sito e delle app che usano gli URL pubblici.

## Tema stagionale e intro

Il parametro `ActiveSeasonalTheme` in `app/src/main/java/it/zgimpianti/dipendenti/EmployeeDesign.kt`
e' impostato su `SeasonalTheme.AUTUMN`: palette marrone identica a iOS
(primario `#75472F`, crema `#F1E2D3`, pulsanti chiari `#E8C5A3`).
L'intro di 3,5 secondi mostra invece l'installazione delle luminarie: facciata al
crepuscolo, luci lungo il tetto e operatore sulla scala. Non e' un tema natalizio
generico: niente alberi, neve o decorazioni. La scena Compose e' disegnata nativamente;
il logo ufficiale e il tocco per saltarla restano invariati. Per ripristinare l'intro
originale impostare `SeasonalTheme.STANDARD`.

## Aggiornamenti obbligatori

### APK di prova 1.6.15 (version code 23)

- La cronologia nell'app di prova mostra ogni evento con le stesse schede degli
  orari precedenti e nuovi, con date leggibili e dettagli delle modifiche.
  La build debug locale non aggiorna il canale di distribuzione.
- Build debug locale per il collaudo personale, non pubblicata e non destinata
  al canale aggiornamenti. Usa il database reale: le azioni disponibili
  modificano dati reali.
- La prima build di prova conteneva classi Firebase duplicate e si chiudeva
  all'avvio. La build corretta e' stata ricompilata in una cartella isolata,
  verificata senza classi duplicate e avviata sul dispositivo di prova. Prima
  di distribuire altre build, verificare gli APK effettivi oltre alla compilazione.
- L'avviso iniziale e la pagina delle modifiche mostrano orari precedenti e
  proposti con pulsanti di accettazione e rifiuto motivato. Per gli allineamenti
  giornalieri la risposta riguarda ancora tutta la giornata; quelli mensili
  supportano decisioni per singolo turno solo dopo la migrazione indicata sotto.
- Il consenso mensile per singolo turno richiede la migrazione locale
  `attendance-month-shift-consent.sql`, non ancora installata sul server.
  Senza di essa le decisioni mensili mostrate dalla nuova schermata non sono
  operative; la grafica e le altre funzioni possono essere controllate.
- Per distribuire successivamente tramite il controllo aggiornamenti usare un
  codice superiore a 23, altrimenti questa installazione non vedrà la release.

### Versione 1.6.14 (version code 22)

- APK firmato con lo stesso certificato della versione 21 e pubblicato nel canale aggiornamenti.
- Contiene il consenso, lo storico e il report degli orari.
- Il download pubblico e il relativo SHA-256 sono stati verificati.

### Aggiornamento 1.6.13 (version code 21)

- Intro aggiornata con il tema dell'installazione delle luminarie, allineata a iOS.
- APK firmato con lo stesso certificato della release precedente e pubblicato sul
  canale aggiornamenti Supabase; download e SHA-256 verificati.
- APK locale: `../../ZG-Dipendenti-Android-build/app/outputs/apk/release/ZG-Dipendenti-1.6.13-v21.apk`.
- SHA-256: `5e17fec8c9c7044fa750a5ab6552254b97ffac923d64f1c77ef84534c59f96de`.

### Aggiornamento 1.6.12 (version code 20)

- Corretto il riepilogo in **Servizi > Orari**: il filtro mensile usa un unico
   `AND` con inizio mese incluso e inizio mese successivo escluso. Supabase Kotlin
   3.8.0 trasmetteva solo il primo dei due filtri separati su `giorno`, includendo
   anche i mesi successivi nel totale.
- Test di regressione sui parametri trasmessi, incluso cambio anno e febbraio bisestile.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.12-v20.apk`, stessa firma della release 19.
- Pubblicata sul canale aggiornamenti Supabase; download pubblico e SHA-256 verificati.
- iOS non presenta lo stesso difetto: i due `URLQueryItem` sono preservati.
   Verificati con i test Swift della richiesta mensile e del riepilogo ore.

### Aggiornamento 1.6.11 (version code 19)

- Ricompilazione successiva alla release 18 pubblicata sul server, con tutte le
  modifiche correnti: tema autunnale e correzione della rotazione inclusi.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.11-v19.apk`, stessa firma dei precedenti.
- Selezionandolo in Pubblica APK, versione e codice sono rilevati automaticamente.
  Build locale, senza pubblicazione automatica della release.

### Aggiornamento 1.6.10 (version code 18)

- La rotazione adatta la schermata senza ricreare l'attivita: conserva navigazione,
  stato dei moduli e richieste in corso, senza ripetere controllo aggiornamenti o intro.
- Il controllo superato resta salvato anche in caso di ricreazione dell'attivita.
  Un nuovo avvio del processo continua a verificare la release; aggiornamenti
  obbligatori, permesso di installazione e riprova dopo un errore restano invariati.
- Test UI `AppUpdateRotationTest`: rotazione durante il controllo e dopo l'accesso,
  una sola ricerca, nessuna nuova modale e stato della schermata conservato.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.10-v18.apk`, stessa firma dei precedenti;
  preparazione locale, senza pubblicazione sul canale automatico.

### Aggiornamento 1.6.9 (version code 17)

- Tema autunnale marrone e intro allineati a iOS, senza modifiche alle funzioni.
- Anche timbratura, promemoria, approvazioni, mezzi e comunicazioni usano la palette.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.9-v17.apk`, stessa firma dei precedenti.
- Build locale: non modifica la release sul canale di aggiornamento automatico.
- Test UI `AppIntroExperienceTest`: durata, salto, ripristino e schermo compatto
  con testo ingrandito verificati su emulatore; screenshot dell'intro autunnale.

### Aggiornamento 1.6.8 (version code 16)

- Ricompilazione con tutte le modifiche Android correnti, incluse assenze e soppressione
  dei promemoria, palette verde, intro ufficiale, mezzi e storico orari.
- Il codice 16 supera il requisito 15 rilevato sul server; il precedente APK v14
  non soddisfaceva quel requisito e continuava a richiedere l'aggiornamento.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.8-v16.apk`, con la stessa firma dei precedenti.
- La compilazione locale non modifica la release pubblicata su Supabase.

### Aggiornamento 1.6.7 (version code 14)

- Oggi mostra l'assenza attiva (mutua, permesso, ferie, aspettativa o maternità)
  fino alla data di fine e nasconde le azioni di timbratura.
- I promemoria locali e push per le timbrature vengono soppressi durante l'assenza;
  l'ingresso è protetto anche da un controllo lato app prima del salvataggio.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.7-v14.apk`.

### Aggiornamento 1.6.4 (version code 10)

- Una sola pausa manuale per turno, con Inizio pausa e Termina pausa sulla stessa timbratura.
- Uscita bloccata durante la pausa; timer netto fermo fino alla ripresa.
- Durata effettiva visibile nello storico, senza pausa automatica ne permessi.
- Prima dell'installazione applicare `migrations/add-manual-attendance-breaks.sql`
  dopo la migrazione intervalli, come indicato nel Quick Start.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.4-v10.apk`.

### Aggiornamento 1.6.3 (version code 9)

- Ripristinati la palette verde originale e l'intro ufficiale, senza tema Halloween.
- Il codice 9 supera il requisito 8 attualmente configurato sul server.
- APK: `~/Desktop/APK AST/ZG-Dipendenti-1.6.3-v9.apk`.
- Versione preparata localmente; la compilazione non pubblica l'aggiornamento.

### Aggiornamento 1.5.1 (version code 7)

- Orari delle timbrature e delle pause sempre in formato `HH:mm`, senza secondi o frazioni, anche nello storico e nei promemoria.
- Timestamp e calcolo delle ore mantengono la precisione originale.
- APK aggiornabile sulla versione precedente: `~/Desktop/APK AST/ZG-Dipendenti-1.5.1-v7.apk`.

### Aggiornamento 1.5.0 (version code 6)

- Timbrature multiple nella giornata, turni oltre mezzanotte e pause tramite uscita/rientro.
- Nessuna detrazione fissa per la pausa; durata basata sugli istanti reali.
- Le aperture multiple preesistenti restano disponibili: selezionare il turno da chiudere
  nella schermata Oggi. La conferma uscita indica data e ora del turno selezionato.
- I turni aperti da oltre 20 ore sono segnalati come da verificare, senza chiusure automatiche.
- Richiede la migrazione `migrations/add-attendance-intervals.sql` gia applicata al server.

All'avvio l'app consulta `android_app_releases` su Supabase prima di mostrare intro o login.
Se trova un `version_code` superiore scarica l'APK dal bucket pubblico `android-releases`,
ne verifica SHA-256 e apre il Package Installer Android. Annullare l'installazione o
negare l'autorizzazione riporta alla schermata obbligatoria: non e' possibile continuare
nell'app. Se Supabase non e' raggiungibile o la release non e' configurata, l'app resta
bloccata e consente di riprovare. Android richiede comunque la conferma di installazione;
solo dispositivi gestiti come device owner possono installare pacchetti senza prompt.

Attivazione iniziale, una sola volta:

1. Eseguire `migrations/add-android-mandatory-updates.sql` nel progetto Supabase.
2. Eseguire `migrations/add-android-release-technician-publishing.sql` per autorizzare
   upload e modifica Storage esclusivamente agli utenti Tecnico attivi.
3. Distribuire la funzione server con `supabase functions deploy publish-android-release
   --project-ref hrqhckksrunniqnzqogk`. La Function verifica JWT, ruolo, versione reale
   nel manifest APK e SHA-256. Il parser condiviso e' `../Admin/apk-metadata.js`.

Per le release successive, un utente Tecnico attivo apre **Pannello Admin > Sistema >
Pubblica APK**, seleziona il file e preme
**Pubblica aggiornamento**. Non servono chiavi Supabase nel browser o un comando di upload.
Version code e versione visibile sono letti automaticamente da `AndroidManifest.xml`
dentro l'APK (non dal nome del file) e non sono modificabili. Un pacchetto di un'altra
app, corrotto o non piu recente viene rifiutato prima dell'upload. Il server ricontrolla
che i metadati corrispondano davvero al pacchetto caricato, evitando cicli di aggiornamento
causati da versioni inserite a mano. Test: `node --test tests/apk-publishing.test.mjs`.
Il primo APK con updater va installato
manualmente; dopo, l'app propone le release pubblicate. Ogni APK deve usare la stessa
chiave di firma; altrimenti Android rifiuta l'aggiornamento. Su Android 8+ il primo
aggiornamento richiede di abilitare una volta "Installa app sconosciute" per ZG Dipendenti.

## Funzioni dipendente

- **Servizi > Orari modificati** elenca le variazioni per mese. Le nuove modifiche
  appaiono all'accesso e richiedono una conferma condivisa tra dispositivi; gli
  allineamenti indicano il dipendente di riferimento e gli orari prima e dopo.
  Lo storico precedente disponibile viene importato senza avvisi retroattivi.
  Richiede le migrazioni `attendance-day-alignment.sql`, `attendance-month-alignment.sql`
  e `attendance-employee-changes.sql`, in quest'ordine.
- Interfaccia ridisegnata per l'uso quotidiano: quattro sezioni fisse **Oggi**, **Lavori**, **Avvisi** e **Servizi**, con icone ed etichette, colori uniformi e azioni principali grandi.
- Intestazione, login e ripristino sessione usano il logo ufficiale ZG Impianti trasparente, incluso come risorsa locale, su sfondo uniforme con la schermata; l'intro mantiene il logo precedente. L'intestazione è centrata rispetto all'intera schermata, senza deformazioni; indietro e profilo occupano spazi simmetrici. Icona di avvio con la grafica ufficiale ZG e fulmini, separata dal logo dell'intestazione e adattiva alle forme del launcher con margini di sicurezza.
- All'apertura a freddo appare una breve intro nativa di 3,5 secondi, senza audio: tracciati ispirati ai circuiti con impulsi verdi, alone morbido e cerchi sottili accompagnano la comparsa del logo ufficiale, senza deformarlo. Etichetta ZG DIPENDENTI, accento luminoso centrale e dissolvenza verso l'app completano la sequenza. Un tocco permette di saltarla. L'app avvia il ripristino della sessione in parallelo; l'intro non attende la rete e non si ripete tornando da altre app, ricreando l'Activity o ripristinandone lo stato. Rispetta la scala animazioni di sistema, inclusa la disattivazione. Non usa video da scaricare o nuovi permessi.
- **Oggi** mostra subito il turno, l'azione di timbratura disponibile e i lavori pianificati/in corso, apribili direttamente senza passare dall'elenco. Lavori conclusi e annullati non occupano la home; i lavori in corso precedono gli altri.
- **Lavori** ha ricerca per titolo, cliente, descrizione e città e parte dai lavori attivi. Il modulo di aggiornamento mette stato, avanzamento e note prima dei dettagli; cliente, componenti e orari sono espandibili. Firma e report restano nell'elenco dei lavori completati.
- **Avvisi** è raggiungibile dalla barra inferiore; archiviazione, ripristino e cancellazione sono nel menu dell'avviso. La cancellazione richiede conferma.
- **Servizi** raccoglie orari, calendario, richieste, mezzi, consegne e profilo. Il calendario ha colonne fisse, indicazione dei giorni con lavori, ritorno a oggi e apertura diretta della lavorazione.
- Le schede dei rientri mostrano l'identificativo della lavorazione principale e gli orari pianificati, senza richiedere l'accesso alla scheda principale.
- **Verifiche** compare in Servizi solo per gli utenti esplicitamente abilitati dal web. L'app serve esclusivamente alla compilazione: apertura di gruppi/tornate per data, ricerca delle schede, correzione di luogo/quadro e dati delle righe, scelta OK/NON OK e **Salva scheda**. Le sezioni sono intestazioni non modificabili. Nessun comando di riordino, aggiunta/eliminazione, duplicazione, spostamento, import/export, PDF o email: la gestione rimane sul web.
- Le nuove tornate vengono preparate dal web come copie delle precedenti, con esiti vuoti. Android mostra **Da verificare**, non assume OK e permette di salvare anche una compilazione parziale. Tutti gli altri campi rimangono invariati finche il dipendente non li corregge esplicitamente. La data della tornata e' visibile ma non modificabile dall'app.
- L'archivio Verifiche mostra sedi e tornate in un elenco compatto: nomi senza prefisso "Gruppo:", allineati a sinistra, icona cartella e freccia. Il nome della cartella aperta resta visibile con ritorno al livello precedente o all'archivio. La ricerca include tutto l'archivio e si puo svuotare con un tocco; le schede sono apribili toccando l'intera riga.
- La marca si sceglie dall'elenco usato sul web; solo **Altro** mostra il campo **Specifica marca**, obbligatorio. Marche personalizzate gia presenti si aprono come Altro e vengono conservate senza modifiche.
- L'ufficio accende l'occhio sulle cartelle web da mostrare su Android: si possono scegliere piu tornate o singole sottocartelle da rivedere. L'app carica solo quelle e le loro sottocartelle, escludendo storico e altre tornate annidate anche dalla ricerca. Selezioni sovrapposte non duplicano i dati. Senza una scelta mostra un avviso, non tutto l'archivio. La selezione viene aggiornata al ritorno in primo piano e ogni 30 secondi; una bozza non piu visibile viene chiusa con avviso. Il server verifica la visibilita anche al salvataggio.
- Una cartella ha spunta **Completata** quando tutte le schede contenute, anche nelle sottocartelle, hanno almeno una riga di verifica e tutti gli esiti sono OK o NON OK. I separatori non contano; schede vuote o esiti mancanti/invalidi non sono completi. Dopo il salvataggio dell'ultimo esito appare **Hai completato [nome cartella]**. Riaprire una cartella completata richiede **Si, modifica / No**; anche una scheda completa trovata tramite ricerca richiede conferma. Gli stati derivano dai dati salvati, non da flag locali.
- La timbratura è condivisa tra home e storico: caricamento o errore non vengono scambiati per un turno non iniziato, i pulsanti sono disabilitati durante il salvataggio e l'uscita richiede conferma. Il turno aperto viene cercato anche nei giorni precedenti; dopo l'uscita e possibile un nuovo ingresso nello stesso giorno. La pausa si registra con Inizio pausa e Termina pausa sullo stesso turno: nessuna detrazione fissa, uscita bloccata in pausa. Il timer netto usa istanti completi e il backend ripartisce le ore per giorno/mese in Europe/Rome. Dopo 20 ore aperte compare un avviso, senza chiusure automatiche. Applicare prima [intervalli](../migrations/add-attendance-intervals.sql) e poi [pause manuali](../migrations/add-manual-attendance-breaks.sql), seguendo [la guida](../QUICK-START-TIMBRATURE.md).
- La conferma di uscita usa una scheda bianca con ora attuale e due pulsanti a tutta larghezza, distanziati: **Conferma uscita** e **Continuo a lavorare**. Solo la conferma avvia la registrazione; chiudere la scheda non modifica il turno.
- Login email/password Supabase e ripristino della sessione.
- La sessione Supabase (token rinnovabile) viene salvata sul dispositivo e ripristinata prima di mostrare il login; la password non viene salvata dall'app. L'indirizzo email viene ricordato sul dispositivo. Se il profilo non è raggiungibile ma la sessione esiste, l'app propone di riprovare o cambiare account invece di richiedere nuovamente le credenziali. Il logout rimuove la sessione e l'email ricordata.
- **Esci dall'account** e' disponibile sia nel profilo (subito sotto il titolo) sia in Servizi. Richiede conferma e torna al login per accedere con altre credenziali; annullare mantiene l'account aperto. Eventuali errori di disconnessione vengono mostrati senza fingere un logout riuscito.
- Cambio password obbligatorio al primo accesso tramite endpoint server autenticato.
- Dashboard, lavorazioni assegnate direttamente/a squadra/multi-assegnate e filtri per stato.
- Avanzamento, note, stato e orari task; firma cliente e report PDF su Supabase Storage.
- Calendario mensile con intervalli, giorni pianificati e scadenze.
- Timbrature ingresso/uscita ripetibili, storico mensile e coordinate GPS facoltative. Inizio e fine pausa manuali sullo stesso turno, una sola pausa per turno e durata effettiva sottratta dalle ore nette.
- Promemoria del turno aperto dopo 8 ore dall'ingresso, anche notturno/festivo; nessun ingresso o pausa programmati a orari fissi. Non limita la durata e non registra uscite automatiche. Il promemoria si puo rimandare di 15, 30 o 60 minuti.
- Richieste con invio e stato: modulo bianco con categorie su piu righe (senza scorrimento orizzontale), dettagli e periodo separati, date facoltative leggibili e rimovibili. Il contenuto scorre mentre invio e annullamento restano visibili; durante l'invio campi e chiusura sono disabilitati. Comunicazioni con lettura, non letta, archivio, cestino e allegati.
- L'elenco richieste separa categoria, titolo, stato, periodo e descrizione; la risposta dell'ufficio ha un riquadro dedicato a tutta larghezza. Il pulsante Aggiorna richieste ricarica lo stato dal server. Le notifiche push alle risposte usano Firebase Cloud Messaging: richiedono l'attivazione server descritta sotto.
- Mezzi con presa, restituzione e cambio autista confermati; profilo e caricamento foto.
- La foto del profilo aggiorna subito lo stato condiviso dell'app e l'avatar circolare nell'intestazione; tornando nel profilo rimane visibile. Il caricamento verifica la conferma del campo `users.foto_profilo` sul server prima di aggiornare la UI. Alla riapertura dell'app la foto viene riletta dal profilo Supabase.
- Conferma consegna kit con ricerca QR/codice, scanner barcode, conteggio componenti, seriali e GPS facoltativo.

L'app contiene esclusivamente funzioni del pannello dipendente; le schermate e le operazioni amministrative restano sul web.

## Attivazione Verifiche

Prima di usare questa sezione applicare la migrazione e distribuire web/API e funzione email come descritto in [SUPABASE_AUTH_IMPLEMENTATION.md](../SUPABASE_AUTH_IMPLEMENTATION.md#verifiche-con-abilitazione-selettiva-web-e-android).
Le abilitazioni non sono incluse nell'APK: si gestiscono da **Gestione utenti > Modifica > Verifiche abilitate** e diventano visibili senza reinstallazione. Anche Tecnico, Titolare e Segreteria devono essere esplicitamente abilitati per consultare le schede.

Il controllo della voce menu viene rinnovato al ritorno in primo piano e ogni 30 secondi. Ogni operazione controlla anche l'abilitazione sul server; una revoca blocca subito le nuove operazioni, non soltanto il menu. Senza rete non si puo confermare l'accesso e vengono mostrati gli errori, non dati vuoti come se il caricamento fosse riuscito.

Le schede richiedono **Salva scheda**: tornando indietro viene chiesta conferma prima di scartare modifiche. La bozza resiste alla rotazione tramite ViewModel, ma non e' un salvataggio offline e non garantisce recupero dopo terminazione del processo: salvare prima di chiudere l'app. Le versioni `updated_at` impediscono di sovrascrivere modifiche concorrenti da web/altro telefono; ricaricare l'archivio se viene segnalato un conflitto.

Per preparare lo storico per data e nuove tornate eseguire anche
[add-verifiche-rounds.sql](../migrations/add-verifiche-rounds.sql) e usare il web:
istruzioni in [Tornate periodiche](../SUPABASE_AUTH_IMPLEMENTATION.md#tornate-periodiche-con-storico-per-data).

Per scegliere la tornata Android applicare poi [add-verifiche-active-round.sql](../migrations/add-verifiche-active-round.sql).
Applicare poi [add-verifiche-visible-folders.sql](../migrations/add-verifiche-visible-folders.sql).
Dal web accendere o spegnere l'occhio direttamente su ogni cartella.
La scelta non modifica schede/esiti e non attiva automaticamente le nuove tornate create.
La precedente selezione singola viene conservata. Per mostrare solo alcuni figli,
spegnere l'occhio del padre e accendere quelli desiderati.

I promemoria timbrature usano notifiche locali Android pianificate dal dispositivo e funzionano senza Firebase. Le push web VAPID/Service Worker restano separate dalle push native FCM.

## Attivazione push risposte richieste (Android)

La sola presenza di `google-services.json` non attiva l'invio dal server.

1. Registrare nel progetto Firebase `zg-dipendenti` l'app `it.zgimpianti.dipendenti`.
   Collocare la configurazione Android in `app/google-services.json` (esclusa da Git).
   Gradle applica Google Services e include Firebase Messaging; Analytics non e' richiesto.
2. Nel SQL Editor del progetto Supabase dell'app (`hrqhckksrunniqnzqogk`), eseguire
   [add-android-request-push.sql](../migrations/add-android-request-push.sql).
   La tabella token non e' leggibile dai client. Le RPC autenticano il chiamante con `auth.uid()`
   e ricavano il dipendente da `users.auth_id`, senza accettare un destinatario fornito dall'app.
3. Abilitare Firebase Cloud Messaging API (HTTP v1) nel progetto Google.
   Creare un account di servizio autorizzato a inviare messaggi FCM per quel progetto
   (permesso `cloudmessaging.messages.create`).
   La chiave JSON privata serve **solo sul server**: non copiarla nel progetto Android,
   nel repository, nell'APK o in chat. Il file `google-services.json` NON e' questa chiave.
4. In Supabase > Edge Functions > Secrets impostare:
   - `FIREBASE_SERVICE_ACCOUNT`: contenuto JSON completo dell'account di servizio.
   - `REQUEST_PUSH_WEBHOOK_SECRET`: un segreto casuale lungo, ad esempio generato localmente
     con `openssl rand -hex 32`; usarlo solo fra webhook e funzione.
   La funzione usa inoltre `SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` forniti da Supabase.
5. Pubblicare dalla radice del repository:
   `supabase functions deploy request-response-push --project-ref hrqhckksrunniqnzqogk`.
   La verifica JWT gateway e' disabilitata nella configurazione della funzione per consentire
   il webhook; **ogni invocazione richiede il segreto dedicato**.
6. In Supabase > Database > Webhooks creare `android-request-response`:
   tabella `public.requests`, evento **UPDATE**, metodo POST,
   URL `https://hrqhckksrunniqnzqogk.supabase.co/functions/v1/request-response-push`,
   header `Content-Type: application/json` e
   `x-request-push-secret: <lo stesso REQUEST_PUSH_WEBHOOK_SECRET>`.
   Non usare una chiave amministrativa come header del webhook.
   La migration imposta REPLICA IDENTITY FULL per includere i vecchi valori.
7. Installare l'APK aggiornato, accedere e consentire le notifiche Android.
   Verificare dal SQL Editor che ci sia un dispositivo registrato con una query che non esponga token:
   `SELECT user_id, updated_at FROM public.android_push_tokens;`.
   Con un utente di test inviare una richiesta e rispondere dal web con l'app in background.
   Verificare la notifica, l'apertura di Richieste, la ricezione in primo piano e
   l'assenza di notifiche del vecchio account dopo Esci/cambio account.

La registrazione token viene ritentata tramite WorkManager in caso di errore di rete;
un errore iniziale e' mostrato nell'app. Il logout revoca prima il token e segnala eventuali errori
senza fingere una disconnessione riuscita. I messaggi sono data-only ad alta priorita',
gestiti anche in background: prima di mostrarli l'app verifica il destinatario locale.
Il contenuto della risposta non viene esposto sulla schermata di blocco.
Toccando la notifica si apre Richieste, solo se l'account corrente corrisponde al destinatario.
Piu dispositivi dello stesso account ricevono la risposta; i token FCM non piu validi vengono rimossi.
Gli aggiornamenti senza cambio di risposta o decisione non notificano; anche note usate come risposta
sono supportate. I messaggi scadono dopo 24 ore e una nuova risposta alla stessa richiesta sostituisce
la relativa notifica. Non si promette la consegna dopo un arresto forzato Android, con notifiche disattivate,
senza Google Play Services o in presenza di restrizioni energetiche del produttore.
Gli errori di invio restituiscono HTTP 5xx e vanno controllati nei log del webhook/funzione;
non e' presente una coda applicativa di riconsegna automatica degli eventi falliti.

Test payload server (Node 24): `node --test supabase/functions/request-response-push/payload.test.ts`.
Le credenziali server e il webhook vanno configurati prima di dichiarare attive le push:
build e test locali non verificano la consegna reale FCM.

### Migrazione unificata Firebase (Android e web)

La nuova integrazione copre risposte alle richieste, lavorazioni (assegnazione diretta,
squadre e assegnazioni multiple, scadenze entro 24 ore), comunicazioni inviate/programmate, esiti delle
approvazioni preventivi per il solo ufficio e promemoria timbratura. Toast di conferma,
badge, cache offline e aggiornamenti realtime restano disponibili: non sono un secondo
trasporto push.

Procedura di attivazione, nell'ordine:

1. Eseguire [add-unified-firebase-push.sql](../migrations/add-unified-firebase-push.sql)
   nel SQL Editor del progetto `hrqhckksrunniqnzqogk`. Richiede la precedente migration
   Android. E' ripetibile e lascia `push_settings.enabled = false`: nessun cutover immediato.
2. In Supabase Vault creare **un solo** secret chiamato `zg_push_webhook_secret`,
   con lo **stesso valore** del secret Edge `REQUEST_PUSH_WEBHOOK_SECRET`.
   Non inserire il valore in file, repository, screenshot o chat.
   Cron/pg_net lo leggono solo sul server. L'account di servizio Firebase rimane
   esclusivamente nel secret Edge `FIREBASE_SERVICE_ACCOUNT`.
3. Distribuire `unified-push`, `request-response-push` e `send-push`.
   La funzione unificata richiede POST con `x-request-push-secret`; non e' un endpoint
   pubblico di invio arbitrario. Le altre due mantengono il comportamento precedente
   finche il flag e' falso, poi cedono il passo alla coda transazionale.
4. Pubblicare i file web aggiornati e installare l'APK aggiornato sui dispositivi.
   Prima del cutover riaprire l'app aggiornata: solo questa versione cancella gli
   allarmi locali precedenti quando riceve l'attivazione. I vecchi APK non sono
   compatibili con i nuovi tipi di notifica.
5. Nel SQL Editor eseguire `SELECT public.set_unified_push_enabled(true);`.
   Il comando rifiuta l'attivazione senza il secret Vault. Il client rilegge il flag
   all'apertura; Android lo ricontrolla ogni minuto mentre l'app e' aperta.
   Web: attivare le notifiche dal pulsante dedicato, su HTTPS; su iOS serve una PWA
   installata e una versione di Safari compatibile con Web Push.
   Il pulsante Notifiche nell'intestazione apre la finestra Notifiche e promemoria:
   contiene lo stato del browser, attivazione/disattivazione e sospensione giornaliera.
   I rinvii compaiono nella stessa finestra quando arriva un promemoria del turno.
6. Collaudare con un account di prova: risposta richiesta, lavorazione diretta/squadra,
   comunicazione specifica e bozza (che NON notifica), logout/cambio account,
   ricezione a schermo spento e apertura della sezione corretta.
   Il test locale non prova la consegna reale del sistema operativo.

Promemoria dopo la migrazione a intervalli: solo uscita dopo 8 ore dall'ingresso del
turno ancora aperto, anche nei giorni precedenti e nel fine settimana.
Nessun ingresso/pausa/fine pausa a orari fissi e nessuna timbratura automatica.
La migrazione a intervalli va applicata dopo quella push unificata.
Una notifica per fase/giorno, ripetuta solo con **Rimanda 15/30/60 minuti**.
**Non ricordare piu per oggi** e' salvato sul server e vale per tutti i dispositivi;
scade con la data di Roma. Chiudere la finestra non pianifica un nuovo promemoria.
Il controllo server avviene ogni 5 minuti, quindi gli orari non sono allarmi al secondo.
Toccando una notifica ormai superata vengono ricontrollate le timbrature.

La coda tiene separati destinatari e dispositivi gia serviti, usa lease per evitare
worker concorrenti, ritenta fino a 8 volte i dispositivi falliti e rimuove i token
FCM `UNREGISTERED`. Un errore su un dispositivo non blocca gli altri. I client
deduplicano l'ID evento. Come per ogni trasporto esterno, una caduta esattamente
tra accettazione FCM e salvataggio dell'esito puo produrre una riconsegna;
non si promette consegna esattamente una volta o dopo arresto forzato Android.
Su Android e web il contenuto OS e' generico e viene verificato il destinatario locale.
Il logout revoca i token prima della sessione.

Diagnostica senza esporre token o segreti:

```sql
SELECT enabled FROM public.push_settings;
SELECT kind,status,count(*) FROM public.push_outbox GROUP BY kind,status;
SELECT id,kind,user_id,attempts,status,retry_at FROM public.push_outbox
WHERE status IN ('failed','pending') ORDER BY created_at DESC LIMIT 20;
SELECT jobid,status,return_message,start_time FROM cron.job_run_details
ORDER BY start_time DESC LIMIT 10;
```

Controllare anche i log Edge `unified-push` e gli esiti HTTP pg_net: la riuscita del
job cron significa che la chiamata e' stata accodata, non che FCM l'abbia consegnata.
Rollback del trasporto: `SELECT public.set_unified_push_enabled(false);`, poi riaprire
i client. Il rollback non ricrea le vecchie subscription web gia sostituite:
vanno riattivate se si torna al vecchio trasporto VAPID.

Test isolati: `node --test tests/firebase-push.test.mjs tests/firebase-delivery.test.mjs`
dalla root. I test SQL usano PGlite (anche tramite `PGLITE_MODULE`); solo pg_cron,
pg_net e Vault sono stub locali, non le regole SQL/destinatari/pianificazione.

### Comunicazioni Interne: Titolare e ufficio

La voce **Comunicazioni Interne** e' sotto **Titolare** nel menu del pannello e nei
Servizi dell'app per Titolare, Segreteria e Tecnico. E' separata dagli annunci aziendali.
Tutti e tre i ruoli attivi possono aprire conversazioni, salvare bozze private e
rispondere. Non e' una casella privata di un singolo tecnico:
ogni conversazione e' condivisa con tutti gli utenti attivi di questi tre ruoli.

Attivazione:

1. Eseguire [add-internal-communications.sql](../migrations/add-internal-communications.sql)
   nel progetto `hrqhckksrunniqnzqogk`, dopo la migrazione Firebase unificata.
2. Eseguire [add-internal-communication-drafts.sql](../migrations/add-internal-communication-drafts.sql)
   dopo la migrazione delle Comunicazioni Interne, per abilitare bozze private e modificabili.
3. Eseguire [add-internal-two-way-messaging.sql](../migrations/add-internal-two-way-messaging.sql)
   per abilitare conversazioni e bozze bidirezionali e notifiche con destinatario esplicito.
4. Distribuire la versione aggiornata della funzione `unified-push` e i file web
   `comunicazioni-interne.*`, `admin-functional.html`, `firebase-web.js`, `firebase-sw.js`.
5. Installare il nuovo APK per aggiornare la schermata nativa; sul web attivare le notifiche nel modale
   Notifiche e promemoria. Non servono nuovi segreti o nuovi webhook.

Oggetto fino a 180 caratteri, testo fino a 10000, massimo 5 allegati da 10 MB per messaggio:
JPEG/PNG/WebP/GIF, PDF, testo, Word e Excel. Il bucket `internal-communications`
e' privato, con accesso verificato per ruolo attivo; i download usano URL firmati per
5 minuti (non condividere questi link). Le bozze non sono visibili agli altri utenti.
La pubblicazione e l'accodamento push avvengono nella stessa transazione, solo dopo
la verifica che tutti i file dichiarati siano caricati. Se un upload fallisce,
testo e selezione rimangono nella schermata per riprovare; non viene inviata una
comunicazione incompleta. I tentativi usano un ID messaggio per evitare doppie
pubblicazioni quando la risposta di rete si perde. Le bozze non completate possono
lasciare file non pubblicati nel bucket; non vengono eliminati automaticamente.

Le bozze sono visibili solo al mittente. Quando il Titolare invia, l'ufficio riceve
"Comunicazione per ufficio da [nome]"; quando scrive l'ufficio, ricevono i Titolari
"Comunicazione da ufficio per [nome]". La push non include oggetto, contenuto o allegati;
il tocco apre la conversazione corretta. La vista aperta si aggiorna ogni 15 secondi e al
ritorno sul web; le push continuano a essere inviate via Firebase con l'app chiusa,
nei limiti di sistema gia descritti. Gli indicatori "da leggere" sono personali.

Il controllo periodico dello stato dei promemoria viene sospeso quando l'app non
e' in primo piano (anche durante la selezione degli allegati) e riparte al ritorno.
Le RPC dei promemoria attendono il ripristino della sessione Supabase prima
dell'invio; gli errori mostrati non includono intestazioni HTTP o dettagli tecnici.

Test SQL isolato: `node --test tests/internal-communications.test.mjs`.
Copre ruoli e revoca, bozze, allegati privati, pubblicazione idempotente,
risposte multiple, letture e destinatari push bidirezionali.

Gli output Gradle vengono scritti nella cartella sorella `ZG-Dipendenti-Android-build`: il nome della cartella workspace contiene `:`, che interferisce con il classpath Kotlin su macOS. Il wrapper usa Gradle 8.14.4; Android Studio seleziona Java 21 dal percorso locale configurato in `.gradle/config.properties`.

## Verifica dell'interfaccia

- Build, test di presentazione e lint: `ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug`.
- Test Compose su un emulatore dedicato: `ANDROID_HOME="$HOME/Library/Android/sdk" ANDROID_SERIAL=emulator-5554 ./gradlew :app:connectedDebugAndroidTest`.
- I test usano esclusivamente dati sintetici e callback locali: non eseguono login né scritture Supabase. Coprono azioni del turno, protezione dai doppi tocchi, apertura diretta dei lavori, ricerca, navigazione annidata/ripristino, calendario e aggiornamento delle lavorazioni.
- `VerificationLogicTest` copre conservazione dei campi JSON web, bozze e gruppi. `VerificationExperienceTest` copre visibilita per utente, assenza dei comandi da ufficio, compilazione/salvataggio, revoca e mantenimento degli esiti vuoti. Mantiene anche i test dei formati documentali condivisi. I test SQL/web/email isolati si trovano nella cartella [tests](../tests).
- I test salvano anteprime PNG nella directory interna `files` dell'app sull'emulatore. Il collaudo dei salvataggi reali, di GPS, fotocamera, allegati e notifiche va completato con un account di prova autorizzato.

La chiave configurata in `app/build.gradle.kts` è la publishable key pubblica già usata dal client web. Non inserire mai una Supabase secret/service-role key nell'app.