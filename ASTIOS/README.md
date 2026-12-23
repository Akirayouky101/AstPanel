# AST Panel e ZG Dipendenti per Apple

Il repository contiene due app SwiftUI distinte: il pannello admin per iPad (`ASTPanel`) e
l'app operativa per iPhone/iPad (`ZGDipendenti`). Entrambe riusano gli account e il backend
Supabase esistenti; la sessione dipendenti è salvata in un portachiavi separato.

## Ore effettive nel pannello admin

Prima del primo passaggio al 100% o allo stato completato di una lavorazione
esistente, ASTPanel presenta un riepilogo consultivo tramite
`task_work_admin_summary(p_task_id)`. Non viene richiesto alla creazione o per
modifiche successive a una lavorazione già al 100%. I giorni sono in
Europe/Rome; i totali usano soltanto intervalli delimitati da timestamp
registrati, compreso l'inizio di una pausa, senza usare l'orologio del telefono.
Le sessioni aperte sono segnalate nominativamente e i totali sono parziali.
Pause sovrapposte, fuori sessione o aperte in una sessione chiusa sono errori.
La visibilità di tutti i rientri
non è garantita dalle policy. In caso di RPC assente o errore è possibile
continuare esplicitamente senza riepilogo: il salvataggio e le operazioni di
chiusura/magazzino rimangono invariati. Gli orari pianificati sono separati.

## Rigenerare i progetti Xcode

Dalla root del repository:

```bash
xcodegen generate --spec ASTIOS/project.yml
xcodegen generate --spec ASTIOS/ZGDipendenti/project.yml
```

Il catalogo `Assets.xcassets` dell'app dipendenti deve restare nei `sources` con
`buildPhase: resources`. La capability Push viene generata tramite
`attributes.SystemCapabilities`; il comando automatico `configure-ios-push.mjs`
corregge la serializzazione del dizionario nelle versioni XcodeGen 2.45.x.
Richiede Node.js e macOS. Gli entitlement rimangono in `ZGDipendenti.entitlements`.
Queste impostazioni preservano icone, illustrazioni e notifiche dopo la rigenerazione.

## Aggiornamento 1.5.1 (build 7)

Gli orari delle timbrature e delle pause sono mostrati solo come `HH:mm`, senza
secondi o frazioni, sia nell'app dipendenti sia nel pannello admin (incluso il CSV).
I timestamp salvati e i calcoli mantengono la precisione originale.
L'aggiornamento nativo richiede una nuova build; il deploy web non aggiorna le app installate.

## ZG Dipendenti per iPhone e iPad

**Servizi > Orari modificati** mostra le variazioni per mese. Le modifiche nuove
richiedono conferma all'apertura; gli allineamenti mostrano il dipendente di
riferimento e gli orari precedenti e nuovi. La conferma è condivisa con Android.
Lo storico precedente disponibile viene importato senza avvisi retroattivi.
Applicare, nell'ordine, `migrations/attendance-day-alignment.sql`,
`migrations/attendance-month-alignment.sql` e `migrations/attendance-employee-changes.sql`
prima di distribuire le nuove app e la pagina amministrativa.

### Aggiornamento 1.6.9 (build 17)

- Icona iOS con la stessa grafica ZG verde e fulmini gialli del launcher Android,
  distinta dal logo dell'intro/header. Sorgente Android `zg_launcher_artwork.png`,
  ridimensionata a 1024x1024 su bianco senza trasparenza per Apple; la forma finale
  dell'icona e' applicata dal sistema operativo.
- Tema autunnale marrone identico ad Android: primario `#75472F`, crema `#F1E2D3`,
  pulsanti chiari `#E8C5A3`, testo `#30251F`, sfondo `#F8F3ED`.
- Intro di 3,5 secondi con foglie, funghi e castagne, titolo AUTUNNO e logo ufficiale
  trasparente; stessa illustrazione PNG e stessi keyframe Android (comparsa morbida,
  scala sfondo da 1,02 a 1, logo animato e dissolvenza finale).
- Tocco per saltare, nessun audio, nessuna ripartenza al rientro dal background;
  Riduci movimento conserva l'illustrazione statica per 0,3 secondi.
- Il PNG deriva dall'illustrazione originale `../assets/mobile/autumn-intro.svg` ed e'
  identico a `AndroidApp/app/src/main/res/drawable-nodpi/autumn_intro.png`.
- Timbratura, promemoria, stati approvati e mezzi aziendali usano i token marroni;
  errori e categorie distinte conservano il loro significato.
- Richiede ricompilazione e installazione da Xcode o distribuzione Apple firmata.
  Test palette, contrasto e uguaglianza delle immagini in `tests/attendance-ios.test.mjs`.

### Aggiornamento 1.6.7 (build 14)

- Palette standard verde `#006B5E`, sfondi e colori condivisi con Android; logo ufficiale
  nel catalogo immagini iOS, centrato nell'header e presente nel login, e icona app ufficiale.
- Intro al lancio del processo: 3,5 secondi, sfondo bianco, circuiti e anelli verdi,
  logo animato, nessun audio e tocco per saltarla. Non riparte al rientro dal background;
  con Riduci movimento attivo mostra brevemente il logo statico.
- Mutua, permesso, ferie, aspettativa e maternità da `giorni_bloccati`: intervalli inclusivi
  in Europe/Rome, destinatari specifici o tutti i dipendenti, termine dell'assenza visibile.
  Le azioni di timbratura e pausa sono nascoste e le scritture ricontrollano l'assenza.
  I turni già aperti non vengono chiusi automaticamente.
- Più turni aperti: selezione esplicita e conservata durante gli aggiornamenti; conferma
  dell'uscita riferita al turno selezionato, con promemoria dei mezzi ancora assegnati.
  Lo stesso pannello operativo è disponibile nello storico, insieme al riepilogo mensile.
- Lavori apribili dalla home e dal calendario nello stesso editor usato dalla lista.
- Le schede dei rientri mostrano l'identificativo della lavorazione principale e gli orari pianificati, senza caricare la lavorazione principale.
  Scorciatoie dirette per richieste, mezzi e consegne; avatar che apre il profilo;
  conferma prima di uscire dall'account.
- Calendario con ritorno a Oggi e indicazione delle assenze; aggiornamento della home
  al rientro in primo piano e delle timbrature ogni 30 secondi nelle schermate operative.
- Notifiche aperte dall'utente instradate alla sezione corretta. Promemoria verificati
  con `clock_push_current`, azioni di rinvio/disattivazione e filtro delle assenze
  nelle notifiche ricevute in primo piano. Gli alert APNs in background sono mostrati
  dal sistema: la loro consegna e l'eventuale soppressione lato server richiedono
  collaudo separato su un iPhone firmato.

Test automatici Swift tramite `node --test tests/attendance-ios.test.mjs` dalla root.
Le scritture con un account reale e la ricezione APNs non sono validate da questi test.
Le giornate dei lavori sono lette sia dal campo `giornate_json` di tipo TEXT (JSON
serializzato dal calendario web), sia come array JSON. Dati malformati restano errori
espliciti: il messaggio identifica risorsa e campo senza mostrare dati della risposta.
Le scorciatoie della home aprono direttamente richieste, mezzi e consegne nello stack
di navigazione di Oggi, senza dipendere dal cambio di scheda Servizi. Mezzi carica e
aggiorna i propri dati all'apertura e con pull-to-refresh, mostra gli errori di caricamento
e delle operazioni e mantiene il pulsante Indietro del navigatore chiamante.
Le conferme di presa e restituzione sono ancorate al pulsante del mezzo selezionato,
non all'intera lista, e mostrano nome, proprieta e targa del veicolo interessato.
Oggi e Servizi usano `NavigationPath` e lo stesso tipo di destinazione, evitando il
confronto di percorsi tipizzati incompatibili al cambio scheda. I moduli aperti dai
navigatori non creano stack annidati; editor e schermate modali conservano il proprio.
La registrazione Firebase attende il token APNs Apple prima di richiedere e salvare
il token FCM; il completamento APNs riavvia automaticamente la registrazione.
Orari segue il layout Android: turno corrente, selettore mese, riepilogo approvato
(ore ordinarie, straordinarie, permessi/ferie e totale), dettaglio mensile e card con
data italiana, tipo, pausa, ingresso/uscita, ore giornaliere e stato di approvazione.
Il riepilogo esclude righe in attesa/rifiutate e usa `ore_giornaliere` per non duplicare
i turni oltre mezzanotte. Lo storico si aggiorna ogni 30 secondi e al rientro in primo
piano; caricamento/errori sono separati dalla home e richieste obsolete non sostituiscono
il mese selezionato.
L'intro ufficiale iOS replica i keyframe Android: easing cubic-bezier (0.4,0,0.2,1),
logo da 0.08 a 0.56, titolo da 0.18 a 0.38, quattro circuiti con punti luminosi,
due anelli, alone radiale, linea con punto centrale e dissolvenza finale da 0.85 a 1.

Target Xcode autonomo in `ZGDipendenti`, separato dal pannello admin. La base operativa
include:

- Login con account Supabase dipendente, sessione rinnovabile nel Portachiavi e cambio password obbligatorio al primo accesso.
- Struttura visuale allineata ad Android: intro, header con logo, tab **Oggi**, **Lavori**, **Avvisi**, **Servizi** e palette autunnale marrone.
- **Oggi**: ingresso/uscita con conferma, piu intervalli nello stesso giorno e turni oltre mezzanotte. Una sola pausa manuale per turno, con **Inizio pausa** e **Termina pausa** sulla stessa timbratura, senza seconda entrata o permessi. L'uscita richiede prima la fine pausa. Il timer netto si ferma durante la pausa e sottrae solo la durata effettiva. Dopo 20 ore aperte mostra un avviso senza chiudere il turno. Prima di distribuire la versione dipendenti **1.6.4 (10)** applicare `migrations/add-manual-attendance-breaks.sql` dopo la migrazione intervalli, seguendo il Quick Start.
- **Lavori**: ricerca per titolo/cliente/descrizione/città, filtri di stato, ordinamento lavori in corso, dettaglio, modifica stato/progresso/note/orari e firma cliente con report PDF.
- **Avvisi**: filtri letti/da leggere/archiviati/eliminati, stato personale, allegati e conferma eliminazione.
- **Servizi**: calendario mensile, storico timbrature, richieste, mezzi, consegne kit con scanner QR/barcode, verifiche abilitate, comunicazioni interne e profilo con foto.
- **Richieste**: creazione e consultazione risposta/stato; **Mezzi**: presa e restituzione; **Consegne**: ricerca/scansione kit, verifica componenti/seriali e conferma.
- **Verifiche**: accesso selettivo dal server, apertura sulla tornata attiva, ricerca nell’archivio, sedi/cartelle/schede, conferma prima di modificare elementi completati, riepilogo OK/da verificare/NON OK, schede lunghe paginate, dettaglio riga con validazione e salvataggio versionato con avviso di modifiche non salvate.
- **Comunicazioni Interne**: thread, risposte, bozze private, invio e letture; download e caricamento autenticati degli allegati (foto, PDF, testo, Word ed Excel; massimo 5 file da 10 MB) per i ruoli Titolare, Segreteria e Tecnico.

La parità Android/iOS è in corso, non ancora completa: le notifiche push iOS sono ora collegate
al trasporto Firebase esistente, con azioni sui promemoria. Per attivarle sul dispositivo occorre
registrare l'app Apple in Firebase, caricare la chiave APNs e applicare la migrazione
`migrations/add-ios-push-tokens.sql`. Restano alcuni flussi documentali e altri strumenti di
gestione delle tornate Verifiche. L'archivio Verifiche iOS copre accesso selettivo, cartelle,
schede, esiti e modifica validata dei dettagli riga; la gestione amministrativa avanzata delle
tornate resta da completare.
La build si avvia sul simulatore, ma login e scritture non sono stati collaudati con un account
reale. Gli aggiornamenti iOS richiedono una nuova build firmata, installabile da Xcode,
tramite Ad Hoc sui dispositivi registrati, TestFlight o App Store.

Compilazione per simulatore dalla root del repository:

```sh
cd ASTIOS/ZGDipendenti
xcodebuild -project ZGDipendenti.xcodeproj -scheme ZGDipendenti \
	-destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

Per installare su un dispositivo reale o distribuire su App Store servono un Apple Developer
Team, firma e provisioning profile configurati in Xcode.
Il progetto Xcode esistente mantiene il team configurato. Se è necessario rigenerarlo con
`xcodegen generate`, riportare il proprio `DEVELOPMENT_TEAM` in `project.yml` prima della
rigenerazione, per non perdere la configurazione di firma.

### Abilitare le notifiche push iOS

1. Registra in Firebase un'app iOS con bundle ID `it.zgimpianti.dipendenti.ios` e scarica
   `GoogleService-Info.plist` nella cartella `ASTIOS/ZGDipendenti/Sources/`. Il file è escluso
   da Git: non aggiungerlo al repository.
2. In Apple Developer abilita Push Notifications per l'identificativo dell'app e carica la chiave
   APNs nel progetto Firebase. La firma Xcode del dispositivo deve includere l'entitlement push.
   Il target include `ZGDipendenti.entitlements` tramite `CODE_SIGN_ENTITLEMENTS` in Debug e Release
   e la capability Push Notifications. Per Run su iPhone l'ambiente APNs e `development`;
   durante l'esportazione per distribuzione Xcode usa l'ambiente previsto dal profilo.
   Se compare l'errore di autorizzazione `aps-environment`, rigenera il provisioning profile
   con Push Notifications abilitato tramite Signing & Capabilities (firma automatica),
   quindi ricompila e reinstalla l'app. Il team deve supportare questa capability.
3. Esegui `migrations/add-ios-push-tokens.sql` nel SQL Editor Supabase **dopo**
   `migrations/add-unified-firebase-push.sql`.
4. Distribuisci gli aggiornamenti alle funzioni `unified-push` e `request-response-push`.
5. Apri l'app su un iPhone firmato, accedi e consenti le notifiche. La schermata **Servizi** mostra
   lo stato della registrazione e permette di riprovare o aprire le impostazioni.

Il simulatore può verificare build e UI, ma la consegna FCM/APNs va collaudata su un iPhone reale
con la configurazione Firebase e APNs valide.

## AST Panel per iPad

App admin nativa SwiftUI. È separata dall’app operativa dipendenti e dal pannello web.

## Stato attuale

- Accesso tramite gli account Supabase esistenti, limitato ai ruoli admin `titolare`, `segreteria` e `tecnico` come nel pannello web.
- Token di sessione salvati nel Portachiavi iOS e rinnovati alla riapertura.
- Dashboard con conteggi live di utenti, clienti, lavorazioni e richieste.
- Menu nativo a schede riallineato alle categorie, ai colori e alle voci del menu amministrativo web.
- Prime schermate per lavorazioni, calendario, clienti, utenti, squadre, fornitori e richieste. Lavorazioni ora supporta creazione, modifica, assegnazione singola, stato e avanzamento, ma non copre ancora wizard, assegnazioni multiple, componenti e tutti i flussi del web.
- La nuova lavorazione si avvia dal giorno scelto nel calendario e usa la RPC transazionale `apple_admin_create_task` in `migrations/apple-task-create.sql`, mantenendo le autorizzazioni RLS dell'utente su lavorazioni e assegnazioni. In caso di errore, il pulsante riprova invia gli stessi dati e identificativo; se si esce o l'app termina occorre controllare il calendario prima di creare di nuovo. La modifica delle lavorazioni esistenti mantiene il percorso precedente. I rientri usano `admin_create_task` e richiedono l'abilitazione dell'app amministratori. Le migrazioni e le autorizzazioni effettive vanno verificate in staging prima del rilascio; senza RPC la creazione viene rifiutata, senza ripiego non atomico.
- Comunicazioni: elenco e filtri, indicatori, azioni rapide, dettaglio, destinatari specifici, upload allegati, anteprima, bozze, invio e programmazione.
- Richieste: ricerca e filtri per stato, tipo e priorità, indicatori di stato, dettaglio e conferma esplicita per approvazione/rifiuto.
- Orari: consultazione per periodo/dipendente/tipo, filtri per stato e ricerca, approvazione/rifiuto con motivazione, inserimento manuale con date distinte di ingresso/uscita e pausa effettiva ed esportazione CSV. Ore nette ripartite per giorno/mese effettivo in Europe/Rome; nessuna pausa fissa. Durata pausa visibile nel dettaglio. Storico modifiche e modifica amministrativa delle timbrature restano da completare.
- Timbratura ufficio: ingresso/uscita ripetibili per l'utente autenticato, con recupero del turno aperto nei giorni precedenti. Inizio e fine pausa sullo stesso turno; uscita bloccata durante la pausa.

Prima di distribuire le app aggiornate applicare [intervalli](../migrations/add-attendance-intervals.sql)
e poi [pause manuali](../migrations/add-manual-attendance-breaks.sql),
seguendo [la guida condivisa](../QUICK-START-TIMBRATURE.md). Lo storico chiuso conserva le ore
salvate. Il nuovo schema e necessario sia all'app dipendenti sia al pannello iPad.
- Acquisti: schermate native per preventivi, ordini interni, ordini fornitori e richieste di preventivo ai fornitori, con righe, stati, dettagli e riepilogo condivisibile. La ricezione ordini, che modifica anche le giacenze, resta esclusa finché non è verificato un flusso transazionale; lo schema delle richieste ai fornitori non espone importi delle offerte per un confronto economico.
- Magazzino: catalogo prodotti, kit, movimenti operatori, danni lavorazione, resi, kiosk, vendita al banco e impegni hanno schermate native con ricerca, filtri e dettagli; sono abilitate solo le scritture con flusso backend verificato (registrazione danni e nuove richieste kiosk). Le azioni che possono disallineare le giacenze restano bloccate finché non è confermata la procedura transazionale effettiva.
- Manutenzione Tecnoalarm: archivio ricercabile, schede native con attività, 22 controlli, misure elettriche, note e firma, modifica ed eliminazione con conferma. L’esportazione PDF presente sul web non è ancora portata nell’app.
- Nuovi moduli nativi: riepilogo cantieri basato sulle lavorazioni, vestiario/articoli, progetti/componenti, aziende, contabilità e storico audit in consultazione; mezzi con creazione/modifica dell’anagrafica e storico assegnazioni in sola lettura; relazioni tecniche con creazione, modifica ed eliminazione. Le verifiche per settore hanno form singolo, modifica ed eliminazione; la griglia dettagliata dei quadri nel web usa colonne non garantite dallo schema base e resta da portare dopo verifica della migrazione. Analytics mostra i conteggi live; Pannello Utente mostra il profilo autenticato.
- Impostazioni: lettura e modifica dell’indirizzo `email_approvazione`; le altre chiavi globali e credenziali restano non esposte nel client.
- Limiti espliciti: le viste consultive non abilitano scritture finanziarie o multi-tabella non verificate; SuperUser rimane escluso dall’app; impostazioni globali e verifica rapida richiedono endpoint/schema effettivi prima di poter essere completati.
- Le funzioni ancora non migrate sono indicate nella relativa schermata con il motivo, senza mostrare una schermata segnaposto come se fosse operativa.
- Questi flussi sono stati compilati ma richiedono ancora collaudo con account autorizzati e dati reali. I moduli già avviati richiedono inoltre il passaggio di completamento: campi e azioni mancanti, flussi secondari, finestre e pannelli interni, gestione degli errori e verifica di parità.

## Piano di lavoro completo

L’obiettivo è la parità funzionale con il pannello web, non la sola presenza delle voci di menu. Le schermate saranno realizzate per flussi completi, mantenendo stile e interazioni coerenti su iPad; le rifiniture visuali finali verranno fatte dopo aver coperto tutte le funzioni.

### 1. Inventario funzionale e fondamenta comuni

- Confrontare ogni voce del menu iPad con la corrispondente pagina web, registrando operazioni, campi, permessi, stati e dipendenze dati.
- Per ciascuna pagina, censire anche viste di dettaglio, form, sheet/modal, selettori, menu contestuali, conferme, allegati, esportazioni e passaggi tra schermate. Nessun controllo interattivo dovrà restare senza comportamento.
- Completare il design system condiviso: navigazione iPad, liste e griglie, ricerca/filtri, stati di caricamento/vuoto/errore, form, validazione e feedback.
- Definire componenti riutilizzabili per sheet/modal adattive, conferme distruttive, selezione di record e messaggi di esito.
- **Obiettivo visivo:** riprodurre il menu, i colori, le gerarchie, le schede, i filtri e i flussi modali del sito in componenti nativi SwiftUI adattati a iPad; non incorporare le pagine web come soluzione sostitutiva.

**Gate:** inventario di tutte le voci e dei flussi secondari; componenti comuni provati sulle schermate già presenti; nessun segnaposto spacciato per funzione completata.

### 2. Operatività e presenze

- **Lavorazioni e calendario:** coprire il ciclo completo di creazione, modifica, assegnazioni a persone/squadre, pianificazione, dettaglio, avanzamento, chiusura e azioni secondarie previste dal web.
- **Orari e timbratura ufficio:** consultazione per dipendente e intervallo, stato live, inserimento e modifica timbrature, approvazioni, storico modifiche, report, esportazione e invio report, ove previsti.
- **Riepilogo cantieri e relazioni tecniche:** consultazione, creazione/modifica e allegati/azioni disponibili nel web.
- **Richieste:** completare tipi, priorità, periodi, filtri, risposta, approvazione/rifiuto e gestione degli stati.
- **Comunicazioni:** bozze, composizione, destinatari, invio/programmazione, modifica, allegati, sondaggi e letture secondo le funzioni effettive del web.
- **Impegni:** consultazione, creazione, assegnazione e aggiornamento.

### 3. Anagrafiche e organizzazione

- **Utenti:** tutti i campi, ruoli, stato, accesso, creazione/modifica/eliminazione e gestione sicura delle credenziali.
- **Clienti, fornitori e aziende:** schede complete, contatti e dati fiscali, ricerca, filtri e azioni disponibili.
- **Squadre:** dati, membri, ruoli e gestione delle assegnazioni.
- Completare tutte le finestre e i form interni già previsti dai moduli avviati.

### 4. Preventivi e acquisti

- **Preventivi**, **ordini interni**, **ordini fornitori**, **preventivi fornitori** e **confronto preventivi**.
- Coprire righe e articoli, quantità, prezzi, stati e passaggi di approvazione, collegamenti a clienti/fornitori/lavorazioni, allegati e documenti, includendo tutti i modali e selettori presenti nel flusso web.

### 5. Magazzino

- **Prodotti**, **kit**, **movimenti operatori**, **danni lavorazione**, **resi fornitori**, **kiosk magazzino** e **vendita al banco**.
- Coprire giacenze, righe di movimento, carico/scarico, ricerca e scansione dove usata, conferme, motivazioni, collegamenti e ricevute/documenti.

### 6. Progetti e risorse

- **Progetti**, **riepilogo cantieri**, **relazioni tecniche**, **condomini**, **mezzi** e **vestiario**.
- Coprire schede, assegnazioni, pianificazione, scadenze, documentazione e operazioni secondarie realmente presenti nel web.

### 7. Verifiche e manutenzioni

- **Verifiche Comune**, **manutenzione** e **verifica rapida**.
- Coprire scadenze, esiti, assegnatari, allegati, storico, creazione/modifica e conferme.

### 8. Analisi e strumenti amministrativi

- **Analytics**, **storico audit**, **impostazioni** e **SuperUser**.
- Portare filtri, intervalli, dettagli, esportazioni e strumenti disponibili, rispettando i ruoli e senza esporre credenziali o privilegi nel client.

### 9. Collaudo di parità e rifinitura

- Verificare ogni voce del menu e ogni azione censita nell’inventario; completare create, lettura, modifica, eliminazione/conferma e casi di errore pertinenti.
- Provare i flussi end-to-end sul simulatore iPad e su un dispositivo, con account autorizzato e dati di test concordati.
- Verificare RLS e autorizzazioni backend, layout adattivo, tastiera, accessibilità, caricamenti, vuoti, errori e operazioni ripetute.
- Fare il passaggio grafico finale su tutte le schermate e le modal, correggendo gerarchie, spaziature, feedback e coerenza.

**Criterio di completamento per ogni modulo:** nessun segnaposto; tutte le azioni e i dettagli/modal censiti sono implementati; errori e stati di caricamento sono visibili; le operazioni rispettano autorizzazioni e comportamento del gestionale web; il flusso è stato verificato.

## Aprire e compilare

Da questa cartella:

```sh
xcodegen generate
open ASTPanel.xcodeproj
```

In Xcode selezionare un simulatore iPad o un dispositivo, quindi compilare il target `ASTPanel`. La configurazione del backend usa lo stesso URL e la stessa chiave publishable già presenti nel client web; le operazioni sono effettuate con la sessione autenticata dell’utente.

Prima della distribuzione, verificare che le policy RLS di Supabase autorizzino soltanto gli amministratori alle operazioni previste: il controllo del ruolo nell’interfaccia non sostituisce i permessi del database.
