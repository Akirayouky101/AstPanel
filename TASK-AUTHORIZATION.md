# Autorizzazioni lavorazioni: candidato locale

Nessuna migrazione o pubblicazione eseguita su Supabase. Non attivare i client
sperimentali delle ore con questo intervento. Le timbrature giornaliere esistenti
non sono sostituite dalle sessioni per lavorazione.

## SQL completo, nell'ordine per il SQL Editor

Ogni collegamento contiene un blocco SQL completo, senza comandi psql.

1. **Sola lettura:** [preflight](migrations/task-authorization-preflight.sql).
   Salvare tutti i risultati, soprattutto l'intero valore `ripristino_sql`,
   **prima** delle modifiche. Legge cataloghi, non righe dei dipendenti.
   Controllare le definizioni prima di condividerle: eventuali segreti
   incorporati nel codice SQL vanno oscurati, non le condizioni autorizzative.
2. **Migrazione autorizzazioni:** [task-authorization.sql](migrations/task-authorization.sql).
3. **Sessioni e pause, senza attivazione UI:** [task-work-clock.sql](migrations/task-work-clock.sql).
   Richiede il blocco 2; conserva la dicitura sperimentale perche il riepilogo
   ore e i flussi nativi completi non sono oggetto di questa correzione.
4. **Blocco separato RPC:** [task-authorization-rpc.sql](migrations/task-authorization-rpc.sql).
   Non modifica trigger o corpi delle funzioni di magazzino. Limita la chiamata
   diretta a `sync_lavorazione_impegno` e aggiunge un controllo amministrativo
   alle tre RPC di disponibilita restituite dai metadati.
5. **Sola lettura:** [postcheck](migrations/task-authorization-postcheck.sql).

Distribuire l'aggiornamento web di `data-migration.js` solo dopo il blocco 2:
usa la nuova RPC per aggiornare il progresso aggregato della principale.
Non pubblicare questo file separatamente prima della migrazione.

I blocchi 2, 3 e 4 sono transazionali e rieseguibili. Se un blocco fallisce,
non continuare con il successivo: risolvere la causa oppure usare il ripristino
salvato. Le scritture ereditate inattese e i ruoli client con BYPASSRLS causano
un errore, non un falso successo.

Prima dell'esecuzione manuale verificare nei risultati del preflight:

- esistenza di `users.foto_profilo`, `admin_app_access`, delle tre RPC di
  disponibilita e della funzione di sincronizzazione;
- `sync_task_component_impegno()` deve essere SECURITY DEFINER e il suo
  proprietario deve conservare EXECUTE sul relativo helper: il blocco 4 verifica
  questa condizione e si annulla altrimenti;
- le policy SELECT di `users` devono consentire gli attuali caricamenti dei
  profili. Non vengono sostituite da questo intervento;
- le definizioni effettive di `can_manage_admin_app_access` e
  `set_admin_app_access` devono proteggere l'abilitazione amministrativa come
  nel codice locale. I due allegati ricevuti non le comprendevano;
- confrontare eventuali altre RPC/viste privilegiate o SQL dinamico con
  l'inventario: il filtro testuale delle query precedenti non prova la loro
  assenza. Questo candidato protegge le vie confermate, non certifica l'intero
  database.

## Permessi applicativi

Amministratori e dipendenti usano entrambi il ruolo PostgreSQL `authenticated`.
Il JWT identifica l'utente tramite `users.auth_id`, non tramite un ID passato
dal client. Mappature duplicate non vengono accettate dagli helper.

| Identita | Letture | Scritture |
|---|---|---|
| Anonimo | Nessuna sulle tre tabelle lavorazioni/assegnazioni/squadre | Nessuna; TRUNCATE e chiamata diretta all'helper magazzino negati |
| Dipendente attivo, onboarding concluso | Lavorazioni assegnate direttamente, multiple o tramite squadra; colleghi nella stessa lavorazione/squadra; solo proprie sessioni e pause | Note, orari pianificati, firma, URL PDF, stato/progresso e data completamento gia usati dal web; solo propria foto profilo |
| Titolare, tecnico, segreteria attivi e con onboarding concluso | Ambito amministrativo, nel rispetto delle altre policy restrittive esistenti | Creazione, assegnazioni, appartenenze, aggiornamento e cancellazione lavorazioni |
| Utente con grant app amministratori abilitato | Come amministratore, indipendentemente dal ruolo web | Come amministratore; i controlli aggiuntivi delle singole RPC native restano invariati |
| Sospeso, primo login o identita ambigua | Nessuna lavorazione/sessione tramite questi helper | Nessuna tramite questi flussi |
| `service_role` / proprietario fidato | Privilegi precedenti, RLS secondo il ruolo | Operazioni server precedenti; nessuna chiave viene esposta ai client |

Il grant UPDATE a livello di tabella su `tasks` resta necessario perche admin e
dipendenti condividono `authenticated`. Non significa che ogni campo sia
modificabile: RLS limita le righe e il trigger `task_auth_protect_fields` controlla
le differenze effettive, con una lista chiusa di campi dipendente.
ID, assegnazioni, cliente, padre, preventivo, titolo e ogni campo nuovo sono
protetti. Rimandare invariati i campi amministrativi non consente di cambiarli.

`users` e `admin_app_access` perdono i grant diretti di scrittura dei client,
anche di colonna. Resta l'aggiornamento della sola foto propria. L'amministrazione
utenti e il completamento del primo accesso devono usare il backend gia presente,
non PATCH diretti delle colonne identitarie.

## Policy e funzioni interessate

- Nessuna policy legacy di `tasks`, `task_assignments` o `team_members` viene
  cancellata: vengono aggiunte le quattro policy **RESTRICTIVE**
  `task_auth_read/insert/update/delete` su ciascuna tabella.
  Una policy base `task_auth_select/insert/update/delete_base` viene creata
  soltanto se manca una policy permissiva applicabile per quell'operazione.
  Le policy SELECT permissive precedenti non vengono scavalcate da un nuovo
  `USING (true)`.
  Le policy permissive `true` non possono scavalcare queste condizioni.
  Eventuali ulteriori policy restrittive precedenti restano efficaci.
- Su `users` vengono aggiunte `task_auth_photo` e `task_auth_photo_guard`.
- `task_work_sessions_read` e `task_work_pauses_read` vengono ricreate come
  restrittive; `task_work_sessions_select` e `task_work_pauses_select` forniscono
  il permesso base di lettura. Una policy legacy permissiva non espone le
  sessioni altrui. Nessun grant client di scrittura rimane su sessioni, pause
  o ricevute, neppure a livello di colonna.
- L'esperimento `task_work_protect_progress` viene scollegato: vietava azioni
  ancora presenti nel web dipendenti. La protezione delle assegnazioni e degli
  altri campi viene svolta da `task_auth_protect_fields`.
- Le RPC `task_work_action`, `task_work_my_state` e
  `task_work_admin_summary` riusano gli helper autorizzativi server.
  I timestamp sono server-side; richieste ripetute con lo stesso identificativo
  restituiscono la ricevuta propria, senza creare altre sessioni. Una ricevuta
  altrui o riusata per un'altra azione viene respinta.
- `task_auth_sync_parent_progress` aggiorna soltanto il progresso aggregato
  della principale: verifica un amministratore o l'assegnazione effettiva ad
  almeno un suo intervento, blocca la principale, calcola la media sul server
  e non restituisce i dati degli altri interventi. Non concede SELECT/UPDATE
  diretti sulla principale a un dipendente assegnato solo al rientro.
- Le RPC di disponibilita mantengono firme, default, proprietari e logica
  precedente, con un controllo amministrativo aggiunto. Il backend
  `service_role` conserva il relativo accesso.

## Problemi confermati e magazzino

Il preflight completo conferma la catena non autorizzata:

- `task_assignments` ha una policy `ALL` permissiva per `authenticated`, con TRUE
  in `USING` e grant completi anche ad `anon`;
- `tasks` ha quattro policy permissive `tasks_*_policy`, tutte aperte a
  `authenticated`; aggiornamenti, inserimenti e cancellazioni non distinguono
  amministratori da dipendenti;
- `team_members` ha RLS disabilitata e privilegi completi ai client; il ruolo
  `PUBLIC` puo avere l'ACL legacy `admin_all` solo tramite un meccanismo
  applicativo, ma i privilegi di tabella restano un bypass indipendente;
- `users` ha soltanto foto profilo modificabile da `authenticated`, ma il
  preflight conferma anche policy identitarie legacy da controllare prima
  dell'applicazione;
- `task_work_sessions`, `task_work_pauses` e `task_work_requests` non compaiono
  nel metadato ricevuto: la migrazione sperimentale resta l'unico punto che li
  crea. Non sono un dato reale gia esistente da proteggere e non sono stati
  applicati;
- `tasks.visit_kind` non e presente nei file o nei risultati ricevuti. Questo
  intervento non lo crea.

Nei metadati `team_members` ha RLS disabilitata e scritture concesse anche
ad `anon`; le tre tabelle concedono inoltre TRUNCATE. Le policy permissive
di lavorazioni e assegnazioni erano state raccolte nella fase precedente.
In memoria l'autoassegnazione rendeva possibile una timbratura vietata.

`sync_lavorazione_impegno(uuid,uuid)`, SECURITY DEFINER e invocabile
pubblicamente, permetteva di annullare un impegno attivo senza autorizzazione.
Il blocco RPC separato corregge **EXECUTE**, non la logica magazzino.

Le tre RPC di disponibilita ricevute erano pubblicamente eseguibili senza
controllo del chiamante; tra le colonne restituite figurano contatti e costo
orario. Non sono stati letti dati reali.

Non e stato confermato un doppio scarico nel caso richiesto: due trigger,
stock iniziale 10, impegno 3, stato completato anche ripetuto => stock 7 e un
solo movimento. Nessun trigger di chiusura viene eliminato o riscritto.

## Verifiche e limiti

Comando locale:

```sh
node --check data-migration.js
node --test tests/task-authorization.test.mjs tests/task-work-clock.test.mjs tests/task-warehouse-closure-regression.test.mjs tests/admin-task-create.test.mjs tests/apple-task-create.test.mjs tests/attendance-protect-user-identity.test.mjs tests/task-return.test.mjs tests/linked-tasks-timeline.test.mjs tests/task-work-summary.test.mjs
```

Esito: 14 test superati. Verificate inoltre, in un'esecuzione locale separata,
le quattro definizioni SQL effettive ricevute nell'allegato: caricate con dati
fittizi, le tre RPC di disponibilita restano funzionanti per l'amministratore
e vengono respinte per il dipendente dopo la correzione.

I test eseguono SQL reale in PostgreSQL/PGlite in memoria, con dati fittizi,
`SET ROLE anon/authenticated/service_role` e identita JWT simulate:

- riproduzione dell'autoassegnazione prima della correzione e rifiuto dopo,
  inclusi spostamento delle proprie assegnazioni e appartenenze;
- creazione/assegnazione web, RPC Android e RPC Apple, grant amministrativo
  esplicito, primo accesso, sospensione e identita ambigua;
- aggiornamenti note/orari/firma/PDF con i campi usati da Android e iOS e
  stato/progresso del web; esecuzione dell'effettivo gestore web per la
  sincronizzazione della principale, senza esporla al dipendente;
- timbrature con assegnazione diretta, multipla e squadra; retry, errori,
  sessioni/pausa proprie ma non quelle di un collega sulla stessa lavorazione;
- revoca di grant residui di colonna e protezione anche con policy legacy
  permissive; errore atomico per scritture ereditate inattese;
- RPC di disponibilita negate ai dipendenti ordinari/anonimi e consentite
  agli amministratori; helper magazzino negato ai client ma ancora utilizzabile
  dal trigger SECURITY DEFINER;
- preflight, postcheck, migrazioni ripetute, ripristino SQL effettivamente
  eseguito e conservazione delle sessioni e delle definizioni magazzino;
- regressione di chiusura stock 10 -> 7, un solo movimento.

Non sono test su dispositivi o su Supabase/PostgREST reale: web, Android e
iOS sono verificati a livello di contratto database/RPC. Nessuna nuova build
o pubblicazione delle app e stata eseguita. Restano necessari smoke test in
staging con account fittizi assegnato/non assegnato e verifica dei join/RLS
effettivi di profili, clienti e squadre.

La regressione individuata in `data-migration.js`, `_syncParentProgress`,
e corretta usando la nuova RPC: il dipendente aggiorna il rientro e richiede
il ricalcolo della principale, senza ottenerne l'accesso diretto. Gli errori
della RPC vengono propagati al percorso di notifica esistente, non ignorati.

`visit_kind`, il riepilogo amministrativo definitivo e l'attivazione delle ore
restano fuori da questa correzione autorizzativa: non viene inventata una
classificazione o applicata una migrazione precedente non ancora collaudata.

## Rilascio preparato ma non applicato: visite, manutenzioni e ore

Un secondo set SQL prepara la parte non coperta dalle migrazioni di autorizzazione
gia applicate:

1. `migrations/task-visits-maintenance-preflight.sql`: sola lettura.
2. `migrations/task-visits-and-maintenance.sql`: crea `tasks.visit_kind`,
   valida i tipi `initial/return/maintenance`, collega rientri e manutenzioni
   alla principale e separa i dati del riepilogo amministrativo.
3. `migrations/task-visits-maintenance-postcheck.sql`: sola lettura.

La migrazione non crea o modifica scarichi, materiali, preventivi o trigger di
chiusura magazzino. Non attiva notifiche. Le tabelle sperimentali delle sessioni
sono gia parte del blocco 3 delle autorizzazioni, ma devono restare fuori dagli
interfacci ore finche il riepilogo non supera il smoke test reale.

Aggiornati localmente i payload web, iOS e Android delle creazioni/rientri:
`visit_kind` viene inviato per `return`, `initial` e `maintenance` dove previsto.
Il riepilogo web distingue ora intervento iniziale, rientri e manutenzioni.
Questi aggiornamenti non sono pubblicati.

Query da eseguire manualmente solo dopo verifica del preflight:

```sql
-- Eseguire migrations/task-visits-maintenance-preflight.sql
```

Controllare che `tasks.visit_kind` sia assente o coerente con il backfill previsto,
che `task_work_*` esista solo se la migrazione timbrature e stata applicata,
e che i trigger magazzino siano identici a quelli registrati nel preflight.
Non usare il postcheck prima della migrazione.

23 test locali superano:
- autorizzazioni, delega app e identita ambigue;
- creazione/rientri web, Android e iOS;
- classificazione initial/return/maintenance;
- assenza di copia materiali nei rientri/manutenzioni;
- riepiloghi separati per tipo di intervento;
- sessioni e pause proprie;
- regressione magazzino 10 -> 7 con un solo movimento.

Mancante al rilascio completo: il test autenticato sul sito online con account
amministratore e dipendente assegnato/non assegnato, per rilevare 403, lista,
calendario, dettaglio e aggiornamento diretto della principale nel percorso
effettivamente pubblicato. Senza credenziali o una pagina browser autenticata
condivisa questo controllo non può essere eseguito in modo affidabile.

## Backup e ripristino selettivo dei file

Backup precedente conservato:
`/Users/akirayouky/Desktop/Siti/AST-Backups/2026-12-11-autorizzazioni-1725`

Nuovo backup delle versioni locali esatte, anche non tracciate:
`/Users/akirayouky/Desktop/Siti/AST-Backups/2026-12-11-autorizzazioni-173446`

Il manifesto distingue file copiati e file creati da zero. Le app native non
sono state modificate in questo intervento. Le altre modifiche locali sono
state lasciate intatte.

Esempio per un singolo file, dalla cartella della repository:

```sh
diff -u ../AST-Backups/2026-12-11-autorizzazioni-173446/migrations/task-work-clock.sql migrations/task-work-clock.sql
cp -p ../AST-Backups/2026-12-11-autorizzazioni-173446/migrations/task-work-clock.sql migrations/task-work-clock.sql
```

Eseguire `cp` solo dopo aver verificato il confronto. Se nel frattempo sono
arrivate altre modifiche, confrontare anche con la copia finale dell'intervento
nel sottopercorso `finale/` del nuovo backup e integrare selettivamente, senza
sovrascrivere l'intero file. Per i file nuovi usare lo stesso confronto prima
di rimuoverli. Nessun reset, checkout o pulizia globale.

## Ripristino selettivo dei permessi SQL

Usare esclusivamente il `ripristino_sql` salvato dal preflight **dello stesso
database e precedente alla migrazione**. Il test locale lo esegue realmente:
ricostruisce policy, ACL di tabella/colonna/funzione, RLS e trigger autorizzativi
precedenti; non cancella sessioni o pause e non tocca trigger magazzino.
Le nuove tabelle delle ore restano conservate ma senza accesso client se prima
non esistevano; le nuove RPC vengono rimosse se prima assenti.

Il ripristino reintroduce anche le autorizzazioni insicure precedenti:
non e una soluzione permanente. Se nel frattempo sono state modificate policy,
grant o funzioni, rieseguire prima il preflight e confrontare i metadati con
lo snapshot originale; non eseguire il vecchio ripristino alla cieca.
