import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const sql = async name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('Tornate datate: copia atomica senza esiti, storico intatto e struttura conservata', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated;
            CREATE SCHEMA auth;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
            GRANT USAGE ON SCHEMA auth TO anon, authenticated;
            GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
            CREATE TABLE public.users(id uuid PRIMARY KEY, auth_id uuid UNIQUE, ruolo text, stato text);
            GRANT SELECT ON public.users TO authenticated;
        `);
        for (const [n, role] of [[1, 'tecnico'], [2, 'dipendente'], [3, 'titolare']]) {
            await db.query("INSERT INTO users VALUES($1,$1,$2,'attivo')", [id(n), role]);
        }
        for (const file of ['add-schede-verifica.sql', 'migrations/add-gruppi-schede.sql', 'migrations/add-parent-gruppi.sql', 'migrations/add-verifiche-access.sql', 'migrations/add-verifiche-rounds.sql']) {
            await db.exec(await sql(file));
        }
        await db.exec(await sql('migrations/add-verifiche-rounds.sql'));
        await db.query("INSERT INTO verifiche_access(user_id,enabled) VALUES($1,true),($2,true)", [id(1), id(2)]);
        await db.query("INSERT INTO gruppi_schede(id,nome) VALUES($1,'Caluso 2026')", [id(10)]);
        await db.query("INSERT INTO gruppi_schede(id,nome,parent_id,note) VALUES($1,'Scuola',$2,'Nota originale')", [id(11), id(10)]);
        await db.query("INSERT INTO gruppi_schede(id,nome,parent_id) VALUES($1,'Piano 1',$2)", [id(12), id(11)]);
        const rows = [
            { ubicazione: 'LUCI', marca: 'ABB', npoli: '2', codice: 'C16', esito: 'OK', futuro: { keep: true } },
            { tipo: 'divisore', testo: 'SEZIONE', altro: 'conservare' },
            { ubicazione: 'PRESE', marca: 'BTicino', npoli: '4', codice: 'C32', esito: 'NON OK' },
            { ubicazione: 'NUOVO', esito: '' }
        ];
        for (const [n, group] of [[20, 10], [21, 11], [22, 12]]) {
            await db.query("INSERT INTO schede_verifica(id,luogo,quadro,data_verifica,gruppo_id,righe) VALUES($1,'Caluso','Q1','2026-01-01',$2,$3)", [id(n), id(group), JSON.stringify(rows)]);
        }
        async function actor(n) {
            await db.exec('RESET ROLE');
            await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(n)]);
            await db.exec('SET ROLE authenticated');
        }
        async function create(date, source = id(10), selected = null, previous = null) {
            return (await db.query('SELECT create_verifiche_round($1,$2,$3,$4,$5) AS id', [id(10), date, source, selected, previous])).rows[0].id;
        }
        const counts = async () => (await db.query('SELECT (SELECT count(*)::int FROM gruppi_schede) AS groups,(SELECT count(*)::int FROM schede_verifica) AS sheets')).rows[0];
        await actor(2);
        await assert.rejects(create('2026-06-01'), /Solo i gestori/);
        await actor(3);
        await assert.rejects(create('2026-06-01'), /Solo i gestori/, 'Gestore non abilitato non puo creare tornate');
        await actor(1);
        const original = (await db.query('SELECT id,luogo,quadro,data_verifica::text,righe FROM schede_verifica ORDER BY id')).rows;
        const firstRound = await create('2026-06-01', id(10), null, '2026-01-01');
        const dates = (await db.query('SELECT id,nome,round_date::text FROM gruppi_schede WHERE parent_id=$1 ORDER BY round_date', [id(10)])).rows;
        assert.deepEqual(dates.map(g => g.nome), ['01/01/2026', '01/06/2026']);
        const oldRound = dates[0].id;
        const historic = (await db.query('SELECT id,luogo,quadro,data_verifica::text,righe FROM schede_verifica WHERE id=ANY($1) ORDER BY id', [[id(20), id(21), id(22)]])).rows;
        assert.deepEqual(historic, original, 'ID, dati, date e risultati storici non cambiano');
        assert.equal((await db.query('SELECT gruppo_id FROM schede_verifica WHERE id=$1', [id(20)])).rows[0].gruppo_id, oldRound);
        assert.equal((await db.query('SELECT parent_id FROM gruppi_schede WHERE id=$1', [id(11)])).rows[0].parent_id, oldRound);
        const expected = rows.map(r => r.tipo === 'divisore' ? r : { ...r, esito: '' });
        const copies = (await db.query('SELECT id,righe,data_verifica::text FROM schede_verifica WHERE NOT(id=ANY($1))', [[id(20), id(21), id(22)]])).rows;
        assert.equal(copies.length, 3);
        for (const sheet of copies) {
            assert.deepEqual(sheet.righe, expected);
            assert.equal(sheet.data_verifica, '2026-06-01');
        }
        const cloneGroups = (await db.query(`WITH RECURSIVE t AS (
            SELECT id,nome,parent_id,note FROM gruppi_schede WHERE id=$1
            UNION ALL SELECT g.id,g.nome,g.parent_id,g.note FROM gruppi_schede g JOIN t ON g.parent_id=t.id
        ) SELECT * FROM t`, [firstRound])).rows;
        assert.equal(cloneGroups.length, 3);
        assert.equal(cloneGroups.find(g => g.nome === 'Scuola').note, 'Nota originale');
        assert.equal(cloneGroups.find(g => g.nome === 'Piano 1').parent_id, cloneGroups.find(g => g.nome === 'Scuola').id);
        const beforeDuplicate = await counts();
        await assert.rejects(create('2026-06-01', oldRound), /Esiste gia/);
        assert.deepEqual(await counts(), beforeDuplicate, 'Duplicato non lascia dati parziali');
        const nextRound = await create('2026-12-01', firstRound);
        assert.ok(nextRound);
        assert.equal((await counts()).sheets, 9, 'Copia solo la tornata scelta, non tutto lo storico');
        await create('2027-01-01', null, [id(20), id(21)]);
        assert.equal((await counts()).sheets, 11, 'Selezione singola/multipla copia solo gli ID scelti');
        const beforeMissing = await counts();
        await assert.rejects(create('2027-02-01', null, [id(20), id(999)]), /non sono disponibili/);
        assert.deepEqual(await counts(), beforeMissing);
        await assert.rejects(create('2027-02-01', id(10)), /Nessuna scheda/, 'Non ricopia automaticamente le altre tornate del contenitore');
        await assert.rejects(create('2027-02-01', oldRound, null, '2026-01-01'), /Archiviazione origine/);
        await db.query("INSERT INTO gruppi_schede(id,nome,parent_id) VALUES($1,'Archivio legacy',null),($2,'18/10/26',$1),($3,'COMUNE',$2)",
            [id(40), id(41), id(42)]);
        for (const [n, group] of [[43, 41], [44, 42]]) {
            await db.query("INSERT INTO schede_verifica(id,luogo,quadro,data_verifica,gruppo_id,righe) VALUES($1,'Legacy','Q1','2026-10-18',$2,$3)",
                [id(n), id(group), JSON.stringify(rows)]);
        }
        const legacyOriginals = (await db.query('SELECT * FROM schede_verifica WHERE id=ANY($1) ORDER BY id', [[id(43), id(44)]])).rows;
        const legacyRound = (await db.query("SELECT create_verifiche_round($1,'2026-11-02',$2) AS id", [id(40), id(41)])).rows[0].id;
        const legacyChildren = (await db.query('SELECT id,nome FROM gruppi_schede WHERE parent_id=$1', [legacyRound])).rows;
        assert.deepEqual(legacyChildren.map(g => g.nome), ['COMUNE'], 'La data precedente non viene ricopiata dentro la nuova');
        const legacyCopies = (await db.query('SELECT gruppo_id,righe,data_verifica::text FROM schede_verifica WHERE gruppo_id=ANY($1)', [[legacyRound, legacyChildren[0].id]])).rows;
        assert.equal(legacyCopies.length, 2);
        assert.ok(legacyCopies.some(s => s.gruppo_id === legacyRound), 'Schede dirette nella nuova data, senza cartella intermedia');
        for (const copy of legacyCopies) { assert.deepEqual(copy.righe, expected); assert.equal(copy.data_verifica, '2026-11-02'); }
        assert.deepEqual((await db.query('SELECT * FROM schede_verifica WHERE id=ANY($1) ORDER BY id', [[id(43), id(44)]])).rows, legacyOriginals);
        await assert.rejects(db.query("SELECT create_verifiche_round($1,'2026-12-02',$2)", [id(41), id(41)]), /non una tornata datata/);
        await assert.rejects(db.query("SELECT create_verifiche_round($1,'2026-10-18',$2)", [id(40), id(41)]), /Esiste gia/);
        await assert.rejects(db.query("SELECT create_verifiche_round($1,'2026-12-02',$1)", [id(40)]), /Nessuna scheda/,
            'Anche le date legacy vengono escluse quando si seleziona il contenitore');
        for (const [name, expectedDate] of [['18/10/26', '2026-10-18'], ['18/10/2026', '2026-10-18'], ['29/02/2028', '2028-02-29'], ['31/02/26', null], ['COMUNE', null]]) {
            assert.equal((await db.query('SELECT verifiche_group_round_date($1,null)::text AS date', [name])).rows[0].date, expectedDate);
        }
        await db.query("INSERT INTO schede_verifica(id,luogo,righe,gruppo_id) VALUES($1,'Dati non validi','{}',$2)", [id(999), id(10)]);
        const beforeInvalid = await counts();
        await assert.rejects(create('2027-03-01', id(10), null, '2027-02-01'), /cannot extract elements/);
        assert.deepEqual(await counts(), beforeInvalid, 'Errore dopo gli INSERT annulla anche gruppi e archiviazione');
        assert.equal((await db.query('SELECT gruppo_id FROM schede_verifica WHERE id=$1', [id(999)])).rows[0].gruppo_id, id(10));
        await db.exec('RESET ROLE');
        // Simula la migrazione tornate originale, senza la funzione aggiunta in seguito.
        await db.exec('DROP FUNCTION public.verifiche_group_round_date(TEXT, DATE)');
        await db.exec(await sql('migrations/add-verifiche-active-round.sql'));
        await db.exec(await sql('migrations/add-verifiche-active-round.sql'));
        const helper = source => source.slice(source.indexOf('CREATE OR REPLACE FUNCTION public.verifiche_group_round_date'),
            source.indexOf('GRANT EXECUTE ON FUNCTION public.verifiche_group_round_date(TEXT, DATE) TO authenticated;'));
        assert.equal(helper(await sql('migrations/add-verifiche-active-round.sql')), helper(await sql('migrations/add-verifiche-rounds.sql')),
            'Le due migrazioni devono usare la stessa interpretazione delle date');
        await actor(1);
        const snapshot = async () => (await db.query('SELECT get_active_verifiche_archive() AS archive')).rows[0].archive;
        assert.deepEqual(await snapshot(), { active_round_id: null, groups: [], sheets: [] });
        await assert.rejects(db.query('SELECT set_active_verifiche_round($1)', [id(10)]), /cartella con la data/);
        await db.query('SELECT set_active_verifiche_round($1)', [legacyRound]);
        const active = await snapshot();
        assert.equal(active.active_round_id, legacyRound);
        assert.equal(active.sheets.length, 2);
        assert.equal(active.groups.find(g => g.id === legacyRound).parent_id, null);
        assert.ok(active.sheets.every(s => s.data_verifica === '2026-11-02'));
        await actor(2);
        await assert.rejects(db.query('SELECT set_active_verifiche_round($1)', [oldRound]), /Solo i gestori/);
        await assert.rejects(db.query('UPDATE verifiche_active_round SET group_id=$1', [oldRound]), /permission denied/);
        assert.equal((await snapshot()).sheets.length, 2);
        const editable = active.sheets[0];
        const save = (sid, version) => db.query('SELECT save_active_verifiche_sheet($1,$2,$3) AS saved',
            [sid, version, JSON.stringify({ luogo: 'Modificato', quadro: 'Q2', righe: [{ esito: 'NON OK' }] })]);
        const saved = (await save(editable.id, editable.updated_at)).rows[0].saved;
        assert.equal(saved.luogo, 'Modificato');
        assert.equal(saved.righe[0].esito, 'NON OK');
        await assert.rejects(save(editable.id, '2000-01-01T00:00:00Z'), /altro utente/);
        await assert.rejects(save(id(43), legacyOriginals[0].updated_at), /tornata attiva/);
        await actor(1);
        await db.query('SELECT set_active_verifiche_round($1)', [firstRound]);
        await actor(2);
        await assert.rejects(save(editable.id, saved.updated_at), /tornata attiva/);
        await actor(1);
        await db.query('SELECT set_active_verifiche_round(null)');
        assert.equal((await snapshot()).sheets.length, 0);
        await actor(3);
        await assert.rejects(snapshot(), /non abilitato/);
        await actor(1);
        await db.query('SELECT set_active_verifiche_round($1)', [legacyRound]);
        await db.exec('RESET ROLE');
        await db.exec(await sql('migrations/add-verifiche-visible-folders.sql'));
        await actor(1);
        const toggle = (folder, visible) => db.query('SELECT set_verifiche_folder_visible($1,$2)', [folder, visible]);
        assert.equal((await snapshot()).active_round_id, legacyRound, 'La migrazione conserva la precedente tornata attiva');
        await toggle(legacyRound, false);
        await toggle(legacyChildren[0].id, true);
        assert.equal((await snapshot()).sheets.length, 1, 'Solo la sottocartella scelta');
        await toggle(firstRound, true);
        const multiple = await snapshot();
        assert.equal(multiple.active_round_id, null);
        assert.equal(multiple.sheets.length, 4);
        assert.equal(multiple.groups.filter(g => g.parent_id === null).length, 2);
        await toggle(legacyRound, true);
        const overlap = await snapshot();
        assert.equal(overlap.sheets.length, 5, 'Selezione padre/figlio non duplica schede');
        assert.equal(new Set(overlap.groups.map(g => g.id)).size, overlap.groups.length);
        await toggle(legacyRound, false);
        assert.equal((await snapshot()).sheets.length, 4, 'Il figlio selezionato resta visibile');
        await actor(2);
        await assert.rejects(toggle(oldRound, true), /Solo i gestori/);
        await assert.rejects(db.query('INSERT INTO verifiche_visible_folders VALUES($1)', [oldRound]), /permission denied/);
        await actor(1);
        await assert.rejects(toggle(id(9999), true), /non trovata/);
        await toggle(firstRound, false);
        await toggle(legacyChildren[0].id, false);
        assert.equal((await snapshot()).sheets.length, 0);
        await db.query('SELECT set_active_verifiche_round($1)', [legacyRound]);
        assert.equal((await snapshot()).active_round_id, legacyRound, 'Compatibilita API precedente');
        await db.exec('RESET ROLE');
        await db.exec(await sql('migrations/add-verifiche-visible-folders.sql'));
        await actor(1);
        assert.equal((await snapshot()).active_round_id, legacyRound, 'Rieseguire SQL non cambia selezioni');
    } finally { await db.close(); }
});

test('Esiti vuoti: nessun OK implicito in tabella, badge, PDF e Excel web', async () => {
    const html = await readFile(new URL('../scheda-verifica-rapida.html', import.meta.url), 'utf8');
    function extract(name) {
        const start = html.indexOf(`    function ${name}(`);
        assert.ok(start >= 0);
        const end = html.indexOf('\n    }', start) + '\n    }'.length;
        return html.slice(start, end);
    }
    const context = vm.createContext({
        righe: [{ esito: '' }], renderRighe() {}, autoSalva() {},
        gestoreTornate: false, schedeSelezionateTornata: new Set()
    });
    vm.runInContext(await readFile(new URL('../verification-uppercase.js', import.meta.url), 'utf8'), context);
    for (const name of ['_buildWsData', '_parseRows', '_htmlSchedaCard', 'toggleEsito']) {
        vm.runInContext(extract(name), context);
    }
    const cells = context._buildWsData('test-id', [{ ubicazione: 'LUCI', esito: '' }]);
    assert.equal(cells[2][5], '');
    assert.equal(context._parseRows(cells, 2)[0].esito, '');
    assert.throws(() => context._parseRows([['1', 'LUCI', '', '', '', 'FORSE']], 0), /non valido/);
    const card = context._htmlSchedaCard({ id: 'test-id', luogo: 'Test', righe: [{ esito: '' }], updated_at: '2026-01-01' });
    assert.match(card, /1 da verificare/);
    assert.doesNotMatch(card, /Tutti OK/);
    context.toggleEsito(0); assert.equal(context.righe[0].esito, 'OK');
    context.toggleEsito(0); assert.equal(context.righe[0].esito, 'NON OK');
    context.toggleEsito(0); assert.equal(context.righe[0].esito, '');
    assert.doesNotMatch(html, /r\.esito\s*\|\|\s*['"]OK['"]/);
});
