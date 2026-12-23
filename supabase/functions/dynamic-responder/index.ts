// Setup type definitions for built-in Supabase Runtime APIs
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const RESEND_API_KEY        = Deno.env.get('RESEND_API_KEY')!;
const SUPABASE_URL          = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_PUBLISHABLE_KEYS = Deno.env.get('SUPABASE_PUBLISHABLE_KEYS');
const SUPABASE_API_KEY      = SUPABASE_PUBLISHABLE_KEYS
  ? (JSON.parse(SUPABASE_PUBLISHABLE_KEYS) as Record<string, string>).default
  : Deno.env.get('SUPABASE_ANON_KEY')!;
const FROM_EMAIL            = Deno.env.get('FROM_EMAIL') ?? 'ordini@zgimpianti.it';
const FROM_NAME             = 'ZG Impianti – Ordini';
const FROM_NAME_PREVENTIVO  = 'Richiesta Preventivo';

const CORS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, x-client-info, content-type',
};

const fmt = (d?: string | null) => {
  if (!d) return '—';
  const [y, m, day] = d.split('-');
  return `${day}/${m}/${y}`;
};

// ── Ordine Fornitore ──────────────────────────────────────────────────────────
function buildOrdineHtml(p: Record<string, unknown>): string {
  const { toName, fornitoreNome, numeroOrdine, oggetto, dataOrdine, dataConsegna, prodotti, destinazioni, note } = p as {
    toName?: string; fornitoreNome: string; numeroOrdine: string; oggetto: string;
    dataOrdine: string; dataConsegna?: string | null;
    destinazioni?: Array<{ id: string; nome: string; indirizzo?: string }>;
    prodotti: Array<{ codice?: string; descrizione: string; quantita: number; um?: string; destinazione_id?: string | null }>;
    note?: string | null;
  };

  const destList = Array.isArray(destinazioni) ? destinazioni : [];

  const itemRow = (r: typeof prodotti[0]) => `
    <tr style="border-bottom:1px solid #f3f4f6">
      <td style="padding:10px 12px;font-size:13px;color:#374151;font-family:monospace">${r.codice ?? '—'}</td>
      <td style="padding:10px 12px;font-size:13px;color:#111827;font-weight:600">${r.descrizione ?? '—'}</td>
      <td style="padding:10px 12px;font-size:13px;color:#374151;text-align:center">${r.quantita ?? 0} ${r.um ?? 'pz'}</td>
    </tr>`;

  const destHeader = (dest: { nome: string; indirizzo?: string }) => `
    <tr style="background:#eff6ff;border-top:2px solid #bfdbfe">
      <td colspan="3" style="padding:10px 14px;font-size:13px;font-weight:700;color:#1d4ed8">
        📍 ${dest.nome}${dest.indirizzo ? ` <span style="font-weight:400;color:#3b82f6">— ${dest.indirizzo}</span>` : ''}
      </td>
    </tr>`;

  let righe = '';
  if (destList.length === 0) {
    righe = (prodotti ?? []).map(itemRow).join('');
  } else {
    destList.forEach(dest => {
      const di = (prodotti ?? []).filter(r => r.destinazione_id === dest.id);
      righe += destHeader(dest);
      righe += di.length > 0 ? di.map(itemRow).join('') : `<tr><td colspan="3" style="padding:8px 20px;color:#9ca3af;font-style:italic;font-size:12px">Nessun articolo</td></tr>`;
    });
    const unassigned = (prodotti ?? []).filter(r => !r.destinazione_id || !destList.find(d => d.id === r.destinazione_id));
    if (unassigned.length > 0) {
      righe += `<tr style="background:#f3f4f6;border-top:2px solid #d1d5db"><td colspan="3" style="padding:10px 14px;font-size:13px;font-weight:700;color:#6b7280">Articoli non assegnati</td></tr>`;
      righe += unassigned.map(itemRow).join('');
    }
  }

  return `<!DOCTYPE html>
<html lang="it"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f9fafb;font-family:'Helvetica Neue',Arial,sans-serif">
<div style="max-width:680px;margin:32px auto;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 4px 24px rgba(0,0,0,0.08)">
  <div style="background:linear-gradient(135deg,#ea580c,#f59e0b);padding:32px 40px">
    <div style="display:flex;align-items:center;gap:16px">
      <div style="font-size:36px">📦</div>
      <div>
        <p style="margin:0 0 2px;font-size:12px;font-weight:700;color:rgba(255,255,255,0.7);text-transform:uppercase;letter-spacing:1px">ZG Impianti Srl</p>
        <h1 style="margin:0;font-size:22px;font-weight:800;color:#fff">Ordine Fornitore</h1>
        <p style="margin:4px 0 0;color:rgba(255,255,255,0.85);font-size:13px">Ufficio Acquisti · ordini@zgimpianti.it</p>
      </div>
    </div>
  </div>
  <div style="padding:32px 40px">
    <p style="margin:0 0 24px;font-size:15px;color:#374151">
      Gentile <strong>${toName ?? fornitoreNome}</strong>,<br><br>
      Le trasmettiamo il seguente ordine. La preghiamo di confermare la ricezione rispondendo a questa email.
    </p>
    <div style="background:#fff7ed;border:2px solid #fed7aa;border-radius:12px;padding:20px;margin-bottom:24px">
      <table style="width:100%;border-collapse:collapse">
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280;width:140px">Numero Ordine</td><td style="padding:6px 0;font-size:14px;font-weight:700;color:#ea580c">${numeroOrdine}</td></tr>
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Oggetto</td><td style="padding:6px 0;font-size:14px;font-weight:600;color:#111827">${oggetto}</td></tr>
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Data Ordine</td><td style="padding:6px 0;font-size:14px;color:#374151">${fmt(dataOrdine)}</td></tr>
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Consegna Prevista</td><td style="padding:6px 0;font-size:14px;color:#374151">${fmt(dataConsegna)}</td></tr>
      </table>
    </div>
    <h3 style="margin:0 0 12px;font-size:15px;font-weight:700;color:#111827">Prodotti Ordinati</h3>
    <div style="border-radius:10px;overflow:hidden;border:1px solid #e5e7eb">
      <table style="width:100%;border-collapse:collapse">
        <thead>
          <tr style="background:linear-gradient(135deg,#7c3aed,#6d28d9)">
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Codice</th>
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Descrizione</th>
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:center;text-transform:uppercase">Q.tà</th>
          </tr>
        </thead>
        <tbody>
          ${righe || '<tr><td colspan="3" style="padding:20px;text-align:center;color:#9ca3af;font-size:13px">Nessun prodotto</td></tr>'}
        </tbody>
      </table>
    </div>
    ${note ? '<div style="margin-top:24px;background:#f9fafb;border-left:4px solid #f59e0b;padding:14px 18px;border-radius:0 10px 10px 0"><p style="margin:0 0 4px;font-size:12px;font-weight:700;color:#92400e;text-transform:uppercase">Note</p><p style="margin:0;font-size:14px;color:#374151">' + note + '</p></div>' : ''}
  </div>
  <div style="background:#f3f4f6;padding:24px 40px;text-align:center;border-top:2px solid #e5e7eb">
    <p style="margin:0 0 8px;font-size:13px;font-weight:700;color:#374151">ZG Impianti Srl</p>
    <p style="margin:0 0 4px;font-size:12px;color:#6b7280">📧 ordini@zgimpianti.it &nbsp;|&nbsp; 🌐 zgimpianti.it</p>
    <p style="margin:12px 0 0;font-size:11px;color:#9ca3af">Questo messaggio è stato generato automaticamente dal gestionale ZG Impianti.<br>Per qualsiasi chiarimento risponda a questa email oppure contatti il nostro ufficio acquisti.</p>
  </div>
</div></body></html>`;
}

function buildPreventivoHtml(p: Record<string, unknown>): string {
  const { toName, fornitoreNome, numeroRichiesta, oggetto, dataRichiesta, dataRispostaEntro, articoli, note } = p as {
    toName?: string; fornitoreNome: string; numeroRichiesta: string; oggetto: string;
    dataRichiesta: string; dataRispostaEntro?: string | null;
    articoli: Array<{ codice?: string; descrizione: string; quantita: number; um?: string }>;
    note?: string | null;
  };

  const righe = (articoli ?? []).map(r => `
    <tr style="border-bottom:1px solid #f0fdfa">
      <td style="padding:10px 12px;font-size:13px;color:#0f766e;font-family:monospace">${r.codice ?? '—'}</td>
      <td style="padding:10px 12px;font-size:13px;color:#111827;font-weight:600">${r.descrizione ?? '—'}</td>
      <td style="padding:10px 12px;font-size:13px;color:#374151;text-align:center">${r.quantita ?? 0} ${r.um ?? 'pz'}</td>
    </tr>`).join('');

  return `<!DOCTYPE html>
<html lang="it"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f9fafb;font-family:'Helvetica Neue',Arial,sans-serif">
<div style="max-width:680px;margin:32px auto;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 4px 24px rgba(0,0,0,0.08)">
  <div style="background:linear-gradient(135deg,#0d9488,#0891b2);padding:32px 40px">
    <div style="display:flex;align-items:center;gap:16px">
      <div style="font-size:40px">📋</div>
      <div>
        <p style="margin:0 0 2px;font-size:12px;font-weight:700;color:rgba(255,255,255,0.7);text-transform:uppercase;letter-spacing:1px">ZG Impianti Srl</p>
        <h1 style="margin:0;font-size:24px;font-weight:800;color:#fff">Richiesta di Preventivo</h1>
        <p style="margin:4px 0 0;color:rgba(255,255,255,0.85);font-size:13px">Ufficio Acquisti · ordini@zgimpianti.it</p>
      </div>
    </div>
  </div>
  <div style="padding:32px 40px">
    <p style="margin:0 0 24px;font-size:15px;color:#374151">
      Gentile <strong>${toName ?? fornitoreNome}</strong>,<br><br>
      Vi chiediamo cortesemente di inviarci un preventivo per i seguenti articoli. La preghiamo di rispondere a questa email con prezzi e disponibilità.
    </p>
    <div style="background:#f0fdfa;border:2px solid #99f6e4;border-radius:12px;padding:20px;margin-bottom:24px">
      <table style="width:100%;border-collapse:collapse">
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280;width:160px">Numero Richiesta</td><td style="padding:6px 0;font-size:14px;font-weight:700;color:#0d9488">${numeroRichiesta}</td></tr>
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Oggetto</td><td style="padding:6px 0;font-size:14px;font-weight:600;color:#111827">${oggetto}</td></tr>
        <tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Data Richiesta</td><td style="padding:6px 0;font-size:14px;color:#374151">${fmt(dataRichiesta)}</td></tr>
        ${dataRispostaEntro ? `<tr><td style="padding:6px 0;font-size:13px;color:#6b7280">Risposta Entro</td><td style="padding:6px 0;font-size:14px;font-weight:700;color:#dc2626">${fmt(dataRispostaEntro)}</td></tr>` : ''}
      </table>
    </div>
    <h3 style="margin:0 0 12px;font-size:15px;font-weight:700;color:#111827">Articoli Richiesti</h3>
    <div style="border-radius:10px;overflow:hidden;border:1px solid #99f6e4">
      <table style="width:100%;border-collapse:collapse">
        <thead>
          <tr style="background:linear-gradient(135deg,#0d9488,#0891b2)">
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Codice</th>
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Descrizione</th>
            <th style="padding:10px 12px;font-size:12px;font-weight:700;color:#fff;text-align:center;text-transform:uppercase">Q.tà</th>
          </tr>
        </thead>
        <tbody>
          ${righe || '<tr><td colspan="3" style="padding:20px;text-align:center;color:#9ca3af;font-size:13px">Nessun articolo</td></tr>'}
        </tbody>
      </table>
    </div>
    ${note ? '<div style="margin-top:24px;background:#f9fafb;border-left:4px solid #0d9488;padding:14px 18px;border-radius:0 10px 10px 0"><p style="margin:0 0 4px;font-size:12px;font-weight:700;color:#0f766e;text-transform:uppercase">Note</p><p style="margin:0;font-size:14px;color:#374151">' + note + '</p></div>' : ''}
  </div>
  <div style="background:#f3f4f6;padding:24px 40px;text-align:center;border-top:2px solid #e5e7eb">
    <p style="margin:0 0 8px;font-size:13px;font-weight:700;color:#374151">ZG Impianti Srl</p>
    <p style="margin:0 0 4px;font-size:12px;color:#6b7280">📧 ordini@zgimpianti.it &nbsp;|&nbsp; 🌐 zgimpianti.it</p>
    <p style="margin:12px 0 0;font-size:11px;color:#9ca3af">Questo messaggio è stato generato automaticamente dal gestionale ZG Impianti.<br>Per rispondere o per chiarimenti, risponda a questa email.</p>
  </div>
</div>
</body></html>`;
}

// ── Richiesta Approvazione Ordine Interno ─────────────────────────────────────
function buildApprovazioneHtml(p: Record<string, unknown>): string {
  const { numero, oggetto, fornitore, totale, approvalUrl, articoli } = p as {
    numero: string; oggetto: string; fornitore?: string; totale?: string;
    approvalUrl: string;
    articoli?: Array<{ codice?: string; descrizione: string; quantita: number; um?: string }>;
  };
  const totaleStr = totale
    ? `€ ${parseFloat(totale).toLocaleString('it-IT', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
    : '—';

  const righeArticoli = (articoli ?? []).map(r => `
    <tr style="border-bottom:1px solid #f3f0ff">
      <td style="padding:7px 10px;font-size:12px;color:#7c3aed;font-family:monospace">${r.codice ?? '—'}</td>
      <td style="padding:7px 10px;font-size:13px;color:#111827">${r.descrizione ?? '—'}</td>
      <td style="padding:7px 10px;font-size:13px;color:#374151;text-align:center;white-space:nowrap">${r.quantita ?? 0} ${r.um ?? 'pz'}</td>
    </tr>`).join('');

  const tabellaArticoli = righeArticoli ? `
    <h3 style="margin:0 0 10px;font-size:13px;font-weight:700;color:#6b7280;text-transform:uppercase;letter-spacing:.5px">Articoli</h3>
    <div style="border-radius:10px;overflow:hidden;border:1px solid #ddd6fe;margin-bottom:28px">
      <table style="width:100%;border-collapse:collapse">
        <thead>
          <tr style="background:linear-gradient(135deg,#7c3aed,#6d28d9)">
            <th style="padding:8px 10px;font-size:11px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Cod.</th>
            <th style="padding:8px 10px;font-size:11px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Prodotto</th>
            <th style="padding:8px 10px;font-size:11px;font-weight:700;color:#fff;text-align:center;text-transform:uppercase">Q.tà</th>
          </tr>
        </thead>
        <tbody>${righeArticoli}</tbody>
      </table>
    </div>` : '';

  return `<!DOCTYPE html>
<html lang="it"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f5f3ff;font-family:'Helvetica Neue',Arial,sans-serif">
<div style="max-width:600px;margin:32px auto;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 4px 24px rgba(0,0,0,0.1)">
  <div style="background:linear-gradient(135deg,#7c3aed,#6d28d9);padding:36px 40px">
    <div style="display:flex;align-items:center;gap:14px">
      <div style="font-size:40px">⏳</div>
      <div>
        <h1 style="margin:0;font-size:22px;font-weight:800;color:#fff">Richiesta di Approvazione</h1>
        <p style="margin:6px 0 0;color:rgba(255,255,255,0.8);font-size:14px">ZG Impianti – Ordini Interni</p>
      </div>
    </div>
  </div>
  <div style="padding:36px 40px">
    <p style="margin:0 0 24px;font-size:15px;color:#374151;line-height:1.6">
      È stato creato un nuovo ordine interno in attesa di approvazione.<br>
      Usa il pulsante qui sotto per visualizzare i dettagli e approvarlo o rifiutarlo.
    </p>
    <div style="background:#f5f3ff;border:2px solid #ddd6fe;border-radius:14px;padding:22px;margin-bottom:28px">
      <table style="width:100%;border-collapse:collapse">
        <tr><td style="padding:8px 0;font-size:12px;color:#6b7280;width:130px;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Numero</td><td style="padding:8px 0;font-size:16px;font-weight:800;color:#7c3aed">${numero}</td></tr>
        <tr><td style="padding:8px 0;font-size:12px;color:#6b7280;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Oggetto</td><td style="padding:8px 0;font-size:15px;font-weight:600;color:#111827">${oggetto}</td></tr>
        ${fornitore ? `<tr><td style="padding:8px 0;font-size:12px;color:#6b7280;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Fornitore</td><td style="padding:8px 0;font-size:14px;color:#374151">${fornitore}</td></tr>` : ''}
        <tr><td style="padding:8px 0;font-size:12px;color:#6b7280;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Totale</td><td style="padding:8px 0;font-size:16px;font-weight:700;color:#059669">${totaleStr}</td></tr>
      </table>
    </div>
    ${tabellaArticoli}
    <div style="text-align:center;margin-bottom:28px">
      <a href="${approvalUrl}" style="display:inline-block;padding:16px 40px;background:linear-gradient(135deg,#7c3aed,#6d28d9);color:#fff;font-size:15px;font-weight:700;text-decoration:none;border-radius:12px;box-shadow:0 4px 14px rgba(124,58,237,0.4)">
        📋&nbsp;&nbsp;Gestisci Approvazione →
      </a>
    </div>
    <p style="margin:0;font-size:12px;color:#9ca3af;text-align:center;line-height:1.6">
      Il link è valido per <strong>30 giorni</strong> e può essere usato una sola volta.<br>
      Se non sei la persona designata, ignora questa email.
    </p>
  </div>
  <div style="background:#f3f4f6;padding:18px 40px;text-align:center;border-top:1px solid #e5e7eb">
    <p style="margin:0;font-size:12px;color:#9ca3af">Generato automaticamente da <strong>ZG Impianti Panel</strong></p>
  </div>
</div>
</body></html>`;
}

// ── Richiesta Approvazione Preventivo Fornitore ───────────────────────────────
function buildApprovazionePreventivoHtml(p: Record<string, unknown>): string {
  const { approvatore, numero, oggetto, fornitore, articoli, approvalUrl } = p as {
    approvatore?: string; numero: string; oggetto: string; fornitore?: string;
    articoli?: Array<{ codice?: string; descrizione: string; quantita: number; um?: string }>;
    approvalUrl: string;
  };

  const righe = (articoli ?? []).slice(0, 10).map(r => `
    <tr style="border-bottom:1px solid #f0fdfa">
      <td style="padding:8px 12px;font-size:12px;color:#0f766e;font-family:monospace">${r.codice ?? '—'}</td>
      <td style="padding:8px 12px;font-size:13px;color:#111827;font-weight:600">${r.descrizione ?? '—'}</td>
      <td style="padding:8px 12px;font-size:13px;color:#374151;text-align:center">${r.quantita ?? 0} ${r.um ?? 'pz'}</td>
    </tr>`).join('');

  const extra = (articoli?.length ?? 0) > 10
    ? `<tr><td colspan="3" style="padding:8px 12px;font-size:12px;color:#9ca3af;font-style:italic;text-align:center">... e altri ${(articoli?.length ?? 0) - 10} articoli</td></tr>`
    : '';

  return `<!DOCTYPE html>
<html lang="it"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f0fdfa;font-family:'Helvetica Neue',Arial,sans-serif">
<div style="max-width:620px;margin:32px auto;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 4px 24px rgba(0,0,0,0.1)">
  <div style="background:linear-gradient(135deg,#0d9488,#0891b2);padding:36px 40px">
    <div style="display:flex;align-items:center;gap:14px">
      <div style="font-size:40px">📋</div>
      <div>
        <h1 style="margin:0;font-size:22px;font-weight:800;color:#fff">Approvazione Richiesta Preventivo</h1>
        <p style="margin:6px 0 0;color:rgba(255,255,255,0.8);font-size:14px">ZG Impianti – Richieste Fornitori</p>
      </div>
    </div>
  </div>
  <div style="padding:36px 40px">
    <p style="margin:0 0 24px;font-size:15px;color:#374151;line-height:1.6">
      ${approvatore ? `Ciao <strong>${approvatore}</strong>,<br><br>` : ''}
      È stata creata una nuova richiesta di preventivo in attesa di approvazione.
      Puoi approvare o rifiutare tramite il pannello qui sotto.<br>
      <span style="font-size:13px;color:#9ca3af;font-style:italic">Nota: anche se rifiutata, la richiesta può essere inviata al fornitore.</span>
    </p>
    <div style="background:#f0fdfa;border:2px solid #99f6e4;border-radius:14px;padding:22px;margin-bottom:24px">
      <table style="width:100%;border-collapse:collapse">
        <tr><td style="padding:7px 0;font-size:12px;color:#6b7280;width:140px;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Numero</td><td style="padding:7px 0;font-size:16px;font-weight:800;color:#0d9488">${numero}</td></tr>
        <tr><td style="padding:7px 0;font-size:12px;color:#6b7280;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Oggetto</td><td style="padding:7px 0;font-size:15px;font-weight:600;color:#111827">${oggetto}</td></tr>
        ${fornitore ? `<tr><td style="padding:7px 0;font-size:12px;color:#6b7280;font-weight:700;text-transform:uppercase;letter-spacing:.5px">Fornitore</td><td style="padding:7px 0;font-size:14px;color:#374151">${fornitore}</td></tr>` : ''}
      </table>
    </div>
    ${articoli?.length ? `
    <h3 style="margin:0 0 10px;font-size:14px;font-weight:700;color:#374151">Articoli (${articoli.length})</h3>
    <div style="border-radius:10px;overflow:hidden;border:1px solid #99f6e4;margin-bottom:24px">
      <table style="width:100%;border-collapse:collapse">
        <thead><tr style="background:linear-gradient(135deg,#0d9488,#0891b2)">
          <th style="padding:9px 12px;font-size:11px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Codice</th>
          <th style="padding:9px 12px;font-size:11px;font-weight:700;color:#fff;text-align:left;text-transform:uppercase">Descrizione</th>
          <th style="padding:9px 12px;font-size:11px;font-weight:700;color:#fff;text-align:center;text-transform:uppercase">Q.tà</th>
        </tr></thead>
        <tbody>${righe}${extra}</tbody>
      </table>
    </div>` : ''}
    <div style="text-align:center;margin-bottom:24px">
      <a href="${approvalUrl}" style="display:inline-block;padding:16px 40px;background:linear-gradient(135deg,#0d9488,#0891b2);color:#fff;font-size:15px;font-weight:700;text-decoration:none;border-radius:12px;box-shadow:0 4px 14px rgba(13,148,136,0.4)">
        📋&nbsp;&nbsp;Apri Pannello Approvazione →
      </a>
    </div>
    <p style="margin:0;font-size:12px;color:#9ca3af;text-align:center;line-height:1.6">
      Il link è personale e può essere usato più volte.<br>
      Se non sei la persona designata, ignora questa email.
    </p>
  </div>
  <div style="background:#f3f4f6;padding:18px 40px;text-align:center;border-top:1px solid #e5e7eb">
    <p style="margin:0;font-size:12px;color:#9ca3af">Generato automaticamente da <strong>ZG Impianti Panel</strong></p>
  </div>
</div>
</body></html>`;
}

// ── Verifica Elettrica ────────────────────────────────────────────────────────
function buildVerificaHtml(p: Record<string, unknown>): string {
  const { oggetto, nSchede, schede } = p as {
    oggetto: string;
    nSchede: number;
    schede: Array<{ luogo: string; quadro: string }>;
  };
  const righeSchede = (schede ?? []).map(s =>
    `<tr style="border-bottom:1px solid #f0fdf4">
      <td style="padding:8px 14px;font-size:13px;font-weight:600;color:#111827">${s.luogo || '—'}</td>
      <td style="padding:8px 14px;font-size:13px;color:#374151">${s.quadro || '—'}</td>
    </tr>`
  ).join('');
  return `<!DOCTYPE html>
<html lang="it"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#f9fafb;font-family:'Helvetica Neue',Arial,sans-serif">
<div style="max-width:680px;margin:32px auto;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 4px 24px rgba(0,0,0,0.08)">
  <div style="background:linear-gradient(135deg,#16a34a,#15803d);padding:32px 40px">
    <div style="display:flex;align-items:center;gap:16px">
      <div style="font-size:36px">📋</div>
      <div>
        <p style="margin:0 0 2px;font-size:12px;font-weight:700;color:rgba(255,255,255,0.7);text-transform:uppercase;letter-spacing:1px">ZG Impianti Srl</p>
        <h1 style="margin:0;font-size:22px;font-weight:800;color:#fff">Verifiche Elettriche</h1>
        <p style="margin:4px 0 0;color:rgba(255,255,255,0.85);font-size:13px">Schede allegate in PDF</p>
      </div>
    </div>
  </div>
  <div style="padding:32px 40px">
    <p style="margin:0 0 20px;font-size:15px;color:#374151">
      In allegato trovi <strong>${nSchede} scheda${nSchede !== 1 ? 'e' : ''} di verifica elettrica</strong> in formato PDF.
    </p>
    <div style="border-radius:10px;overflow:hidden;border:1px solid #dcfce7">
      <table style="width:100%;border-collapse:collapse">
        <thead>
          <tr style="background:linear-gradient(135deg,#16a34a,#15803d)">
            <th style="padding:10px 14px;font-size:12px;font-weight:700;color:#fff;text-align:left">Luogo</th>
            <th style="padding:10px 14px;font-size:12px;font-weight:700;color:#fff;text-align:left">Quadro / Pannello</th>
          </tr>
        </thead>
        <tbody>${righeSchede}</tbody>
      </table>
    </div>
  </div>
  <div style="background:#f3f4f6;padding:24px 40px;text-align:center;border-top:2px solid #e5e7eb">
    <p style="margin:0 0 4px;font-size:13px;font-weight:700;color:#374151">ZG Impianti Srl</p>
    <p style="margin:0;font-size:12px;color:#6b7280">📧 ordini@zgimpianti.it &nbsp;|&nbsp; 🌐 zgimpianti.it</p>
  </div>
</div></body></html>`;
}

// ── Handler principale ────────────────────────────────────────────────────────
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: CORS });
  }

  const authorization = req.headers.get('Authorization');
  const accessToken = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!accessToken) {
    return new Response(JSON.stringify({ error: 'Non autorizzato' }), {
      status: 401,
      headers: { ...CORS, 'Content-Type': 'application/json' }
    });
  }

  const authClient = createClient(SUPABASE_URL, SUPABASE_API_KEY, {
    auth: { persistSession: false, autoRefreshToken: false }
  });
  const { data: { user }, error: authError } = await authClient.auth.getUser(accessToken);
  if (authError || !user) {
    return new Response(JSON.stringify({ error: 'Non autorizzato' }), {
      status: 401,
      headers: { ...CORS, 'Content-Type': 'application/json' }
    });
  }

  try {
    const payload = await req.json();
    const { to, tipo } = payload;

    if (!to) {
      return new Response(JSON.stringify({ error: 'Email destinatario mancante' }), {
        status: 400, headers: { ...CORS, 'Content-Type': 'application/json' }
      });
    }

    let html: string;
    let subject: string;
    let fromName: string;
    if (tipo === 'verifica') {
      const verificationClient = createClient(SUPABASE_URL, SUPABASE_API_KEY, {
        global: { headers: { Authorization: `Bearer ${accessToken}` } },
        auth: { persistSession: false, autoRefreshToken: false }
      });
      const { data: allowed, error: permissionError } = await verificationClient.rpc('can_access_verifiche');
      if (permissionError || allowed !== true) {
        return new Response(JSON.stringify({ error: 'Accesso Verifiche non abilitato' }), {
          status: 403, headers: { ...CORS, 'Content-Type': 'application/json' }
        });
      }
      html     = buildVerificaHtml(payload);
      subject  = (payload.oggetto as string) || 'Verifiche Elettriche – ZG Impianti';
      fromName = 'ZG Impianti – Verifiche';
    } else if (tipo === 'preventivo') {
      html     = buildPreventivoHtml(payload);
      subject  = `[${payload.numeroRichiesta}] Richiesta Preventivo – ZG Impianti`;
      fromName = FROM_NAME_PREVENTIVO;
    } else if (tipo === 'approvazione') {
      html     = buildApprovazioneHtml(payload);
      subject  = `⏳ Approvazione richiesta – Ordine ${payload.numero} – ZG Impianti`;
      fromName = FROM_NAME;
    } else if (tipo === 'approvazione_preventivo') {
      html     = buildApprovazionePreventivoHtml(payload);
      subject  = `⏳ Approvazione richiesta preventivo ${payload.numero} – ZG Impianti`;
      fromName = FROM_NAME;
    } else {
      html     = buildOrdineHtml(payload);
      subject  = `[${payload.numeroOrdine}] ${payload.oggetto} – ZG Impianti`;
      fromName = FROM_NAME;
    }

    // CC opzionale: accetta sia stringa singola che array
    let ccArray: string[] | undefined;
    if (Array.isArray(payload.cc) && payload.cc.length > 0) {
      ccArray = (payload.cc as string[]).filter(Boolean);
    } else if (typeof payload.cc === 'string' && payload.cc) {
      ccArray = [payload.cc];
    }

    // Allegato PDF opzionale (base64)
    let attachments: Array<{ filename: string; content: string }> | undefined;
    if (payload.allegato && payload.nomeAllegato) {
      attachments = [{ filename: payload.nomeAllegato as string, content: payload.allegato as string }];
    }

    const resendRes = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { 'Authorization': `Bearer ${RESEND_API_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from:    `${fromName} <${FROM_EMAIL}>`,
        to:      [to],
        ...(ccArray?.length ? { cc: ccArray } : {}),
        ...(attachments?.length ? { attachments } : {}),
        subject,
        html,
      }),
    });

    const data = await resendRes.json();

    if (!resendRes.ok) {
      console.error('Resend error:', data);
      return new Response(JSON.stringify({ error: data.message ?? 'Errore invio email' }), {
        status: 500, headers: { ...CORS, 'Content-Type': 'application/json' }
      });
    }

    return new Response(JSON.stringify({ success: true, id: data.id }), {
      headers: { ...CORS, 'Content-Type': 'application/json' }
    });

  } catch (err) {
    console.error('Function error:', err);
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' }
    });
  }
});
