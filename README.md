<<<<<<< HEAD
# AST Panel - Gestionale Aziendale

Sistema di gestione completo con integrazione Supabase.

## 🚀 Deploy su Vercel

Questo progetto è configurato per il deploy automatico su Vercel.

### Prerequisiti

- Account Vercel (gratuito)
- Account Supabase (già configurato)
- Repository GitHub

### Variabili d'Ambiente

Il progetto utilizza le seguenti credenziali Supabase (già integrate nel codice):

- **Supabase URL**: `https://hrqhckksrunniqnzqogk.supabase.co`
- **Supabase Anon Key**: Già configurata in `supabase-client.js`

### Deploy Steps

1. **Push su GitHub**:
   ```bash
   git add .
   git commit -m "Ready for production deploy"
   git push origin main
   ```

2. **Importa su Vercel**:
   - Vai su [vercel.com](https://vercel.com)
   - Click "New Project"
   - Importa il repository GitHub
   - Vercel rileverà automaticamente la configurazione da `vercel.json`
   - Click "Deploy"

3. **Configurazione Post-Deploy**:
   - RLS: Disabilitato per development (vedi `disable-rls.sql`)
   - Per production: riabilitare RLS e configurare policy

## 📁 Struttura Progetto

```
/Admin          - Pagine amministrazione
  index.html    - Login page
  admin-functional.html - Dashboard admin
  
/               - Pagine gestione (root)
  gestione-clienti.html
  gestione-squadre.html
  gestione-lavorazioni.html
  gestione-utenti.html
  calendario-admin.html
  calendario-dipendente.html
  pannello-utente.html

/Api            - API utilities
/Utenti         - User assets

File chiave:
  supabase-client.js    - Client Supabase
  data-migration.js     - Layer migrazione dati
  auth-helper.js        - Autenticazione
  modal-system.js       - Sistema modale
```

## 🔧 Funzionalità

- ✅ Gestione Clienti (CRUD completo)
- ✅ Gestione Squadre con membri
- ✅ Gestione Lavorazioni in Lista, con filtro iniziale «Da fare» e filtri «In corso» e «Completate». Il dettaglio ha URL `gestione-lavorazioni.html?lavorazione=<UUID>`; tornando all'elenco si ritrovano filtri, ricerca e posizione. Dal dettaglio, la modifica usa `?lavorazione=<UUID>&modifica=1`, con giornate modificabili e avviso per le modifiche non salvate. Nelle barre inferiori di dettaglio e modifica sono disponibili i ritorni all'elenco e alla Dashboard.
- ✅ Gestione Utenti e ruoli
- ✅ Calendario Admin e Dipendente
- ✅ Dashboard con statistiche real-time
- ✅ Menu delle sezioni e impostazioni delle notifiche nella Dashboard; le pagine amministrative espongono «Torna alla Dashboard» e usano tutta la larghezza disponibile.
- ✅ Autenticazione basata su sessione
- ✅ Export CSV
- ✅ Modal personalizzate

## 🗄️ Database

Backend: **Supabase PostgreSQL**

### Tabelle:
- `users` - Utenti del sistema
- `clients` - Clienti
- `teams` - Squadre di lavoro
- `team_members` - Membri squadre
- `tasks` - Lavorazioni
- `components` - Componenti lavorazioni
- `task_components` - Relazione task-componenti
- `requests` - Richieste
- `communications` - Comunicazioni

## 🛠️ Sviluppo Locale

```bash
# Avvia server
python3 -m http.server 3005

# Apri browser
open http://localhost:3005/Admin/index.html
```

## 📝 Note di Sicurezza

⚠️ **IMPORTANTE per Production**:

1. Riabilitare RLS in Supabase
2. Configurare policy di sicurezza appropriate
3. Implementare JWT authentication
4. Validazione server-side
5. Rate limiting
6. HTTPS obbligatorio

## 📄 Licenza

Proprietario - AST Panel © 2025
=======
# GestioneLavorazioni - Test Deploy

Piattaforma di gestione aziendale completa con 3 pannelli dedicati.

## 🎯 Struttura

- **👥 Pannello Dipendenti** - Gestione lavorazioni personali
- **⚙️ Pannello Amministratori** - Controllo organizzazione
- **💻 Pannello Sviluppatore** - Tools tecnici e database

## 🚀 Deploy

Questo è un test deploy per verificare la funzionalità prima dello sviluppo completo.

## 🛠 Stack Tecnico

- **Frontend**: Next.js 14 + TypeScript
- **Database**: Supabase (PostgreSQL)
- **Auth**: Supabase Auth
- **Storage**: Supabase Storage
- **Deploy**: Vercel

## 📱 Features

### Pannello Dipendenti (PWA)
- ✅ Lavorazioni (Oggi, Da Eseguire, Eseguite, Sospese)
- ✅ Richieste (Permessi, Ferie, Materiali, Mezzi)
- ✅ Note Personali con tag e ricerca
- ✅ Calendario eventi
- ✅ Comunicazioni aziendali
- ✅ Gestione documenti

### Pannello Admin (macOS App)
- ⏳ Gestione utenti
- ⏳ Creazione lavorazioni
- ⏳ Approvazione richieste
- ⏳ Dashboard analytics

### Pannello Dev
- ⏳ Database management
- ⏳ API monitoring
- ⏳ System configuration
>>>>>>> c86d622e6b11df772558f5edb6034a4430941544
