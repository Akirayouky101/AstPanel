/**
 * ================================================
 * TASK CREATION WIZARD - Sistema Guidato Creazione Lavorazioni
 * ================================================
 * 4 Step workflow per creare lavorazioni complete
 */

// ===================================
// MODAL HELPERS
// ===================================

function showWizardAlert(message, type = 'warning') {
    // For success, use a non-blocking toast instead of a modal
    if (type === 'success') {
        return new Promise((resolve) => {
            // Remove any existing toasts
            document.querySelectorAll('.ast-toast').forEach(n => n.remove());
            const cfgBg = { success: 'bg-green-500', info: 'bg-blue-500' };
            const cfgIcon = { success: 'fa-check-circle', info: 'fa-info-circle' };
            const n = document.createElement('div');
            n.className = `ast-toast fixed top-5 right-5 z-[99999] flex items-center gap-3 px-5 py-3.5 rounded-2xl shadow-2xl border border-green-400 ${cfgBg[type] || 'bg-green-500'} text-white text-sm font-semibold max-w-sm`;
            n.style.cssText = 'animation: slideInRight .25s ease;';
            n.innerHTML = `
                <i class="fas ${cfgIcon[type] || 'fa-check-circle'} text-lg flex-shrink-0"></i>
                <span class="flex-1 leading-snug">${message}</span>
                <button onclick="this.parentElement.remove()" class="ml-1 opacity-70 hover:opacity-100 transition-opacity flex-shrink-0">
                    <i class="fas fa-times text-xs"></i>
                </button>`;
            document.body.appendChild(n);
            setTimeout(() => {
                n.style.transition = 'opacity .4s, transform .4s';
                n.style.opacity = '0';
                n.style.transform = 'translateX(20px)';
                setTimeout(() => { n.remove(); }, 400);
            }, 3500);
            resolve(true);
        });
    }

    return new Promise((resolve) => {
        const icons = {
            warning: '⚠️',
            error: '❌',
            success: '✅',
            info: 'ℹ️'
        };
        
        const colors = {
            warning: 'orange',
            error: 'red',
            success: 'green',
            info: 'blue'
        };
        
        const icon = icons[type] || icons.info;
        const color = colors[type] || colors.info;
        
        const modal = document.createElement('div');
        modal.className = 'fixed inset-0 bg-black bg-opacity-50 z-[9999] flex items-center justify-center p-4';
        modal.innerHTML = `
            <div class="bg-white rounded-xl shadow-2xl max-w-md w-full p-6 animate-scale-in">
                <div class="text-center mb-4">
                    <div class="text-6xl mb-3">${icon}</div>
                    <p class="text-lg text-gray-800">${message}</p>
                </div>
                <button class="w-full bg-${color}-600 hover:bg-${color}-700 text-white font-bold py-3 rounded-xl transition-colors">
                    OK
                </button>
            </div>
        `;
        
        document.body.appendChild(modal);
        
        const button = modal.querySelector('button');
        button.onclick = () => {
            modal.remove();
            resolve(true);
        };
    });
}

function showWizardConfirm(message) {
    return new Promise((resolve) => {
        const modal = document.createElement('div');
        modal.className = 'fixed inset-0 bg-black bg-opacity-50 z-[9999] flex items-center justify-center p-4';
        modal.innerHTML = `
            <div class="bg-white rounded-xl shadow-2xl max-w-md w-full p-6 animate-scale-in">
                <div class="text-center mb-6">
                    <div class="text-6xl mb-3">⚠️</div>
                    <p class="text-lg text-gray-800">${message}</p>
                </div>
                <div class="flex gap-3">
                    <button id="cancelBtn" class="flex-1 bg-gray-200 hover:bg-gray-300 text-gray-800 font-bold py-3 rounded-xl transition-colors">
                        Annulla
                    </button>
                    <button id="confirmBtn" class="flex-1 bg-blue-600 hover:bg-blue-700 text-white font-bold py-3 rounded-xl transition-colors">
                        Continua
                    </button>
                </div>
            </div>
        `;
        
        document.body.appendChild(modal);
        
        document.getElementById('cancelBtn').onclick = () => {
            modal.remove();
            resolve(false);
        };
        
        document.getElementById('confirmBtn').onclick = () => {
            modal.remove();
            resolve(true);
        };
    });
}

class TaskWizard {
    constructor() {
        this.currentStep = 1;
        this.totalSteps = 4;
        this.wizardData = {
            // Step 1: Dati Base
            titolo: '',
            cliente_id: null,
            descrizione: '',
            priorita: 'media',
            data_inizio: '',
            scadenza: '',
            ora_inizio: '',
            ora_fine: '',
            giornate: [],
            categoria: '',
            tags: [],
            
            // Step 2: Assegnazione
            assigned_user_id: null,
            assigned_team_id: null,
            assigned_users: [], // Array per multi-utente
            tipo_assegnazione: 'multi', // sempre multi (dipendenti)
            
            // Step 3: Dettagli e Componenti
            ore_stimate: 0,
            costo_stimato: 0,
            indirizzo_lavoro: '',
            coordinate_gps: null,
            componenti: [], // {prodotto_id, quantita, note}

            // Interventi collegati
            parent_task_id: null
            
            // Step 4: Conferma (autogenerata)
        };
    }

    // ===================================
    // GESTIONE NAVIGAZIONE WIZARD
    // ===================================
    
    async iniziaWizard() {
        this.currentStep = 1;
        this.resetData();
        await this.renderWizard();
        this.showStep(1);
    }

    async nextStep() {
        if (await this.validateCurrentStep()) {
            if (this.currentStep < this.totalSteps) {
                this.currentStep++;
                this.showStep(this.currentStep);
            }
        }
    }

    prevStep() {
        if (this.currentStep > 1) {
            this.currentStep--;
            this.showStep(this.currentStep);
        }
    }

    async goToStep(stepNumber) {
        if (stepNumber >= 1 && stepNumber <= this.totalSteps) {
            // Valida tutti i passaggi precedenti
            for (let i = 1; i < stepNumber; i++) {
                if (!await this.validateStep(i)) {
                    await showWizardAlert(`Completa prima lo step ${i}`, 'warning');
                    return;
                }
            }
            this.currentStep = stepNumber;
            this.showStep(stepNumber);
        }
    }

    showStep(stepNumber) {
        // Nascondi tutti gli step
        for (let i = 1; i <= this.totalSteps; i++) {
            const stepEl = document.getElementById(`wizard-step-${i}`);
            if (stepEl) {
                stepEl.classList.add('hidden');
            }
        }
        
        // Mostra step corrente
        const currentStepEl = document.getElementById(`wizard-step-${stepNumber}`);
        if (currentStepEl) {
            currentStepEl.classList.remove('hidden');
        }

        // Aggiorna progress bar
        this.updateProgressBar();
        
        // Aggiorna pulsanti navigazione
        this.updateNavigationButtons();
        
        // Carica dati specifici dello step
        this.loadStepData(stepNumber);
    }

    updateProgressBar() {
        const progressBar = document.getElementById('wizard-progress-bar');
        const progressText = document.getElementById('wizard-progress-text');
        const percentage = (this.currentStep / this.totalSteps) * 100;
        
        if (progressBar) {
            progressBar.style.width = `${percentage}%`;
        }
        
        if (progressText) {
            progressText.textContent = `Step ${this.currentStep} di ${this.totalSteps}`;
        }

        // Aggiorna step indicators
        for (let i = 1; i <= this.totalSteps; i++) {
            const indicator = document.getElementById(`step-indicator-${i}`);
            if (indicator) {
                indicator.classList.remove('active', 'completed');
                if (i < this.currentStep) {
                    indicator.classList.add('completed');
                } else if (i === this.currentStep) {
                    indicator.classList.add('active');
                }
            }
        }
    }

    updateNavigationButtons() {
        const prevBtn = document.getElementById('wizard-prev-btn');
        const nextBtn = document.getElementById('wizard-next-btn');
        const submitBtn = document.getElementById('wizard-submit-btn');

        if (prevBtn) {
            prevBtn.disabled = this.currentStep === 1;
        }

        if (nextBtn && submitBtn) {
            if (this.currentStep === this.totalSteps) {
                nextBtn.classList.add('hidden');
                submitBtn.classList.remove('hidden');
            } else {
                nextBtn.classList.remove('hidden');
                submitBtn.classList.add('hidden');
            }
        }
    }

    // ===================================
    // VALIDAZIONE STEP
    // ===================================

    async validateCurrentStep() {
        return await this.validateStep(this.currentStep);
    }

    async validateStep(stepNumber) {
        switch(stepNumber) {
            case 1:
                return await this.validateStep1();
            case 2:
                return await this.validateStep2();
            case 3:
                return await this.validateStep3();
            case 4:
                return await this.validateStep4();
            case 5:
                return true; // Conferma sempre valida
            default:
                return false;
        }
    }

    step1Errors() {
        const errors = {};
        if (!this.wizardData.titolo || this.wizardData.titolo.trim() === '') {
            errors.titolo = 'Inserisci un titolo per la lavorazione';
        }
        if (!this.wizardData.cliente_id) {
            errors.cliente = 'Seleziona un cliente';
        }
        if (!this.wizardData.scadenza) {
            errors.data = 'Inserisci una data di scadenza';
        }
        return errors;
    }

    async validateStep1() {
        const message = Object.values(this.step1Errors())[0];
        if (message) {
            await showWizardAlert(message, 'warning');
            return false;
        }
        return true;
    }

    step2Error() {
        return (!this.wizardData.assigned_users || this.wizardData.assigned_users.length === 0)
            && !this._duplicateTeamId && !(this._editPageMode && this.wizardData.assigned_team_id)
            ? (this._editPageMode ? 'Seleziona almeno un dipendente o una squadra' : 'Seleziona almeno un dipendente') : '';
    }

    async validateStep2() {
        const message = this.step2Error();
        if (message) {
            await showWizardAlert(message, 'warning');
            return false;
        }
        return true;
    }

    async validateStep3() {
        if (this.wizardData.ore_stimate <= 0) {
            return await showWizardConfirm('Non hai inserito le ore stimate. Continuare?');
        }
        return true;
    }

    validateStep4() {
        // Step disponibilità è opzionale
        return true;
    }

    // ===================================
    // CARICAMENTO DATI STEP
    // ===================================

    async loadStepData(stepNumber) {
        switch(stepNumber) {
            case 1:
                await this.loadClienti();
                this.populateStep1Form();
                break;
            case 2:
                await this.loadDipendentiESquadre();
                this.populateStep2Form();
                break;
            case 3:
                await this.loadProdottiMagazzino();
                this.populateStep3Form();
                // Se c'è un kit pendente da pre-caricare, fallo automaticamente
                if (this._pendingKitId) {
                    const kidToLoad = this._pendingKitId;
                    try {
                        await this.preloadKitComponenti(kidToLoad);
                        this._pendingKitId = null;
                    } catch (error) {
                        await showWizardAlert('Errore caricamento kit: ' + error.message, 'error');
                    }
                }
                break;
            case 4:
                // STEP 4: Riepilogo finale
                this.generaRiepilogo();
                break;
        }
    }

    async loadClienti() {
        try {
            const { data, error } = await supabaseClient
                .from('clients')
                .select('*')
                .order('ragione_sociale');
            
            if (error) throw error;
            
            // Salva clienti in cache globale per il wizard picker
            window._wizardClientiCache = data;
        } catch (error) {
            console.error('Errore caricamento clienti:', error);
            window._wizardClientiCache = [];
        }
    }

    async loadDipendentiESquadre() {
        try {
            // Carica dipendenti (ruoli lowercase)
            const { data: dipendenti, error: errDip } = await supabaseClient
                .from('users')
                .select('*')
                .in('ruolo', ['dipendente', 'tecnico', 'titolare', 'segreteria', 'esterno'])
                .order('nome');
            
            if (errDip) throw errDip;

            // Salva in cache globale per il picker
            window._wizardDipendentiCache = dipendenti;

            // Carica squadre
            const { data: squadre, error: errSq } = await supabaseClient
                .from('teams')
                .select('*')
                .order('nome');
            
            if (errSq) throw errSq;

            // Le squadre ora sono gestite dal picker (non serve popolare un select)
            window._wizardSquadreCache = squadre;
        } catch (error) {
            console.error('Errore caricamento dipendenti/squadre:', error);
        }
    }

    async loadProdottiMagazzino() {
        try {
            const { data, error } = await supabaseClient
                .from('components')
                .select('*')
                .gt('quantita_disponibile', 0)
                .order('nome');
            
            if (error) throw error;

            const container = document.getElementById('wizard-prodotti-container');
            if (!container) return;

            if (!data || data.length === 0) {
                container.innerHTML = `
                    <div class="text-center py-8 text-gray-500">
                        <i data-lucide="package-x" class="w-12 h-12 mx-auto mb-2 opacity-50"></i>
                        <p class="font-medium">Nessun prodotto disponibile in magazzino</p>
                        <p class="text-sm mt-1">Aggiungi prodotti dalla sezione Magazzino</p>
                    </div>
                `;
                lucide.createIcons();
                return;
            }

            // Suggerimenti intelligenti basati su categoria
            const categoriaSuggerimenti = this.getSuggerimentiPerCategoria();
            const prodottiSuggeriti = data.filter(p => 
                categoriaSuggerimenti.some(s => 
                    p.name.toLowerCase().includes(s.toLowerCase()) ||
                    (p.warehouse_categories && p.warehouse_categories.name && 
                     p.warehouse_categories.name.toLowerCase().includes(s.toLowerCase()))
                )
            );

            container.innerHTML = `
                ${prodottiSuggeriti.length > 0 ? `
                    <div class="mb-4 p-3 bg-blue-50 border border-blue-200 rounded-lg">
                        <div class="flex items-center gap-2 mb-2">
                            <i data-lucide="sparkles" class="w-4 h-4 text-blue-600"></i>
                            <span class="text-sm font-semibold text-blue-900">Componenti Suggeriti per "${this.wizardData.categoria || 'questa categoria'}"</span>
                        </div>
                        <div class="space-y-2">
                            ${prodottiSuggeriti.map(prod => this.renderProdottoCard(prod, true)).join('')}
                        </div>
                    </div>
                    <div class="mb-2 text-sm font-medium text-gray-700">Altri Prodotti Disponibili:</div>
                ` : ''}
                <div class="space-y-2 max-h-60 overflow-y-auto">
                    ${data.filter(p => !prodottiSuggeriti.includes(p)).map(prod => this.renderProdottoCard(prod, false)).join('')}
                </div>
            `;
            lucide.createIcons();
        } catch (error) {
            console.error('Errore caricamento prodotti:', error);
            const container = document.getElementById('wizard-prodotti-container');
            if (container) {
                container.innerHTML = `
                    <div class="text-center py-8 text-red-500">
                        <i data-lucide="alert-circle" class="w-12 h-12 mx-auto mb-2"></i>
                        <p class="font-medium">Errore caricamento prodotti</p>
                        <p class="text-sm mt-1">${error.message}</p>
                    </div>
                `;
                lucide.createIcons();
            }
        }
    }

    renderProdottoCard(prod, isSuggerito) {
        const categoryName = prod.warehouse_categories ? prod.warehouse_categories.name : '';
        return `
            <div class="flex items-center gap-3 p-3 ${isSuggerito ? 'bg-blue-50 border-blue-300' : 'bg-gray-50'} rounded border hover:shadow-md transition-shadow">
                <input type="checkbox" 
                       id="prod-${prod.id}" 
                       class="w-4 h-4"
                       onchange="window.taskWizard.toggleProdotto('${prod.id}')">
                <label for="prod-${prod.id}" class="flex-1 cursor-pointer">
                    <div class="flex items-center gap-2">
                        <span class="font-medium">${prod.name}</span>
                        ${isSuggerito ? '<span class="text-xs bg-blue-600 text-white px-2 py-0.5 rounded-full">SUGGERITO</span>' : ''}
                        ${categoryName ? `<span class="text-xs text-gray-500">${categoryName}</span>` : ''}
                    </div>
                    <div class="text-sm text-gray-600">
                        Disponibili: ${prod.quantity} ${prod.unit || 'pz'}
                        ${prod.price ? ` • €${prod.price}/${prod.unit || 'pz'}` : ''}
                    </div>
                </label>
                <input type="number" 
                       id="qta-${prod.id}" 
                       min="1" 
                       max="${prod.quantity}"
                       value="1"
                       class="w-20 px-2 py-1 border rounded"
                       disabled>
            </div>
        `;
    }

    getSuggerimentiPerCategoria() {
        const categoria = (this.wizardData.categoria || '').toLowerCase();
        const mappingSuggerimenti = {
            'elettrico': ['cavo', 'filo', 'interruttore', 'presa', 'lampada', 'led', 'quadro'],
            'idraulico': ['tubo', 'raccordo', 'valvola', 'rubinetto', 'sifone', 'guarnizione'],
            'manutenzione': ['olio', 'filtro', 'cinghia', 'bullone', 'vite'],
            'termoidraulico': ['caldaia', 'radiatore', 'termostato', 'valvola'],
            'climatizzazione': ['condizionatore', 'filtro aria', 'gas refrigerante'],
            'edile': ['cemento', 'malta', 'mattone', 'intonaco', 'pittura'],
            'falegnameria': ['legno', 'compensato', 'vite', 'colla', 'vernice']
        };

        for (const [key, suggerimenti] of Object.entries(mappingSuggerimenti)) {
            if (categoria.includes(key)) {
                return suggerimenti;
            }
        }
        return [];
    }

    toggleProdotto(prodottoId) {
        const checkbox = document.getElementById(`prod-${prodottoId}`);
        const qtyInput = document.getElementById(`qta-${prodottoId}`);
        
        if (checkbox && qtyInput) {
            qtyInput.disabled = !checkbox.checked;
            
            if (checkbox.checked) {
                this.wizardData.componenti.push({
                    prodotto_id: prodottoId,
                    quantita: parseInt(qtyInput.value) || 1
                });
            } else {
                this.wizardData.componenti = this.wizardData.componenti.filter(
                    c => c.prodotto_id !== prodottoId
                );
            }
        }
    }

    async verificaDisponibilita() {
        const container = document.getElementById('wizard-disponibilita-container');
        if (!container) return;

        container.innerHTML = '<div class="text-center py-8"><i data-lucide="loader" class="animate-spin mx-auto"></i></div>';
        lucide.createIcons();

        try {
            const result = await window.availabilityChecker.trovaDipendenteDisponibile(
                new Date(),
                new Date(this.wizardData.scadenza),
                this.wizardData.ore_stimate || 8
            );

            if (result.success && result.candidati && result.candidati.length > 0) {
                container.innerHTML = `
                    <div class="space-y-4">
                        <h4 class="font-semibold text-lg">✅ Dipendenti disponibili trovati</h4>
                        ${result.candidati.map((dip, index) => `
                            <div class="p-4 border rounded ${index === 0 ? 'bg-green-50 border-green-300' : 'bg-gray-50'}">
                                <div class="flex items-center justify-between">
                                    <div>
                                        <div class="font-medium">${dip.nome}</div>
                                        <div class="text-sm text-gray-600">
                                            ${dip.taskAttivi} task attivi • ${dip.oreDisponibili}h libere
                                        </div>
                                        <div class="text-xs text-green-600 font-medium mt-1">
                                            Score: ${dip.score}% ${dip.raccomandato ? '⭐' : ''}
                                        </div>
                                    </div>
                                    <button onclick="window.taskWizard.applicaSuggerimentoDisponibilita('${dip.userId}')"
                                            class="px-4 py-2 bg-blue-600 text-white rounded hover:bg-blue-700">
                                        ${index === 0 ? '⭐ Consigliato' : 'Seleziona'}
                                    </button>
                                </div>
                            </div>
                        `).join('')}
                    </div>
                `;
            } else {
                container.innerHTML = `
                    <div class="text-center py-8 text-gray-500">
                        <i data-lucide="alert-circle" class="w-12 h-12 mx-auto mb-2"></i>
                        <p>Nessun dipendente disponibile nel periodo richiesto</p>
                    </div>
                `;
            }
            
            lucide.createIcons();
        } catch (error) {
            console.error('Errore verifica disponibilità:', error);
            container.innerHTML = `
                <div class="text-center py-8 text-red-600">
                    <i data-lucide="x-circle" class="w-12 h-12 mx-auto mb-2"></i>
                    <p>Errore verifica disponibilità</p>
                </div>
            `;
            lucide.createIcons();
        }
    }

    async applicaSuggerimentoDisponibilita(userId) {
        this.wizardData.assigned_user_id = userId;
        this.wizardData.tipo_assegnazione = 'multi';
        this.wizardData.disponibilita_verificata = true;
        this.wizardData.suggerimento_accettato = true;
        
        await showWizardAlert('Dipendente selezionato! Procedi alla conferma.', 'success');
        await this.nextStep();
    }

    async generaRiepilogo() {
        console.log('📋 [WIZARD] generaRiepilogo() chiamato');
        
        const container = document.getElementById('wizard-riepilogo-container');
        if (!container) {
            console.error('❌ [WIZARD] Container wizard-riepilogo-container non trovato!');
            return;
        }

        console.log('📊 [WIZARD] Dati wizard per riepilogo:', this.wizardData);

        // Carica dati cliente, utenti e team
        const clienteNome = document.getElementById('wizardClientPickerLabel')?.querySelector('span')?.textContent ||
            document.getElementById('wizardClientPickerLabel')?.textContent?.trim() || 'N/D';
        console.log('👤 [WIZARD] Cliente selezionato:', clienteNome);
        
        let assegnazioneHTML = '';
        
        // ASSEGNAZIONE DIPENDENTI (sempre multi)
        if (this.wizardData.assigned_users?.length > 0) {
            console.log('👥 [WIZARD] Caricando dipendenti:', this.wizardData.assigned_users.length);
            
            const userIds = this.wizardData.assigned_users.map(u => u.user_id);
            
            const { data: users } = await supabaseClient
                .from('users')
                .select('id, nome, cognome, ruolo, email')
                .in('id', userIds);
            
            assegnazioneHTML = `
                <div class="space-y-2">
                    ${this.wizardData.assigned_users.map(assignment => {
                        const user = users?.find(u => u.id === assignment.user_id);
                        if (!user) return '';
                        return `
                            <div class="bg-white border border-purple-300 rounded-lg p-3">
                                <div class="flex items-center justify-between">
                                    <div class="flex items-center gap-3 flex-1">
                                        <div class="w-10 h-10 rounded-full bg-purple-600 text-white flex items-center justify-center font-bold">
                                            ${user.nome[0]}${user.cognome[0]}
                                        </div>
                                        <div class="flex-1">
                                            <div class="font-semibold">${user.nome} ${user.cognome}</div>
                                            <div class="text-xs text-gray-500">${user.email}</div>
                                            <div class="text-xs font-medium text-purple-700">${user.ruolo}</div>
                                        </div>
                                    </div>
                                    <div class="text-sm text-gray-600">
                                        ${assignment.ore_assegnate || this.wizardData.ore_stimate || 0}h
                                    </div>
                                </div>
                            </div>
                        `;
                    }).join('')}
                </div>
            `;
        }

        // COMPONENTI/PRODOTTI
        let prodottiHTML = '';
        if (this.wizardData.componenti?.length > 0) {
            const productIds = this.wizardData.componenti.map(c => c.prodotto_id);
            const { data: products } = await supabaseClient
                .from('components')
                .select('*')
                .in('id', productIds);
            
            prodottiHTML = `
                <div class="space-y-2">
                    ${this.wizardData.componenti.map(comp => {
                        const product = products?.find(p => p.id === comp.prodotto_id);
                        if (!product) return '';
                        return `
                            <div class="bg-white border border-green-200 rounded-lg p-3 flex items-center justify-between">
                                <div class="flex items-center gap-3">
                                    <div class="w-8 h-8 bg-green-100 rounded flex items-center justify-center">
                                        <i data-lucide="package" class="w-4 h-4 text-green-600"></i>
                                    </div>
                                    <div>
                                        <div class="font-medium text-sm">${product.nome}</div>
                                        <div class="text-xs text-gray-500">${product.sku || product.codice || ''}</div>
                                    </div>
                                </div>
                                <div class="text-sm font-semibold text-green-700">
                                    x${comp.quantita} ${product.unita_misura || 'pz'}
                                </div>
                            </div>
                        `;
                    }).join('')}
                </div>
            `;
        }

        container.innerHTML = `
            <div class="space-y-6">
                <!-- Dati Base -->
                <div class="bg-blue-50 border border-blue-200 rounded-lg p-4">
                    <h4 class="font-semibold text-lg mb-3 flex items-center gap-2">
                        <i data-lucide="file-text" class="w-5 h-5"></i>
                        Dati Lavorazione
                    </h4>
                    <div class="space-y-2 text-sm">
                        <div class="flex justify-between">
                            <span class="font-medium">Titolo:</span> 
                            <span class="text-gray-700">${this.wizardData.titolo}</span>
                        </div>
                        <div class="flex justify-between">
                            <span class="font-medium">Cliente:</span> 
                            <span class="text-gray-700">${clienteNome}</span>
                        </div>
                        <div class="flex justify-between">
                            <span class="font-medium">Priorità:</span> 
                            <span class="text-gray-700">${this.getPrioritaIcon(this.wizardData.priorita)} ${this.wizardData.priorita.toUpperCase()}</span>
                        </div>
                        <div class="flex justify-between">
                            <span class="font-medium">Scadenza:</span> 
                            <span class="text-gray-700">${new Date(this.wizardData.scadenza).toLocaleDateString('it-IT')}</span>
                        </div>
                        ${(this.wizardData.ora_inizio || this.wizardData.ora_fine) ? `
                        <div class="flex justify-between">
                            <span class="font-medium">Orario:</span> 
                            <span class="text-gray-700">${this.wizardData.ora_inizio || '--:--'} → ${this.wizardData.ora_fine || '--:--'}</span>
                        </div>` : ''}
                        ${this.wizardData.categoria ? `
                            <div class="flex justify-between">
                                <span class="font-medium">Categoria:</span> 
                                <span class="text-gray-700">${this.wizardData.categoria}</span>
                            </div>
                        ` : ''}
                        ${this.wizardData.descrizione ? `
                            <div class="mt-2 pt-2 border-t">
                                <span class="font-medium block mb-1">Descrizione:</span>
                                <p class="text-gray-600 text-xs">${this.wizardData.descrizione}</p>
                            </div>
                        ` : ''}
                    </div>
                </div>

                <!-- Assegnazione -->
                <div class="bg-green-50 border border-green-200 rounded-lg p-4">
                    <h4 class="font-semibold text-lg mb-3 flex items-center gap-2">
                        <i data-lucide="users" class="w-5 h-5"></i>
                        Assegnazione
                        ${this.wizardData.assigned_users?.length > 0 ? 
                            `<span class="text-xs bg-purple-500 text-white px-2 py-1 rounded-full">${this.wizardData.assigned_users.length} dipendenti</span>` : ''}
                    </h4>
                    ${assegnazioneHTML || '<p class="text-gray-500 text-sm">Nessuna assegnazione</p>'}
                </div>

                <!-- Dettagli Tecnici -->
                <div class="bg-purple-50 border border-purple-200 rounded-lg p-4">
                    <h4 class="font-semibold text-lg mb-3 flex items-center gap-2">
                        <i data-lucide="wrench" class="w-5 h-5"></i>
                        Dettagli Tecnici
                    </h4>
                    <div class="space-y-2 text-sm">
                        <div class="flex justify-between">
                            <span class="font-medium">Ore stimate:</span> 
                            <span class="text-gray-700">${this.wizardData.ore_stimate || 0} h</span>
                        </div>
                        ${this.wizardData.indirizzo_lavoro ? `
                            <div class="flex justify-between">
                                <span class="font-medium">Indirizzo:</span> 
                                <span class="text-gray-700">${this.wizardData.indirizzo_lavoro}</span>
                            </div>
                        ` : ''}
                    </div>
                </div>

                <!-- Componenti/Prodotti -->
                ${this.wizardData.componenti?.length > 0 ? `
                    <div class="bg-amber-50 border border-amber-200 rounded-lg p-4">
                        <h4 class="font-semibold text-lg mb-3 flex items-center gap-2">
                            <i data-lucide="package" class="w-5 h-5"></i>
                            Materiali Necessari
                            <span class="text-xs bg-amber-500 text-white px-2 py-1 rounded-full">${this.wizardData.componenti.length}</span>
                        </h4>
                        ${prodottiHTML}
                    </div>
                ` : ''}
            </div>
        `;

        lucide.createIcons();
        console.log('✅ [WIZARD] Riepilogo generato con successo');
    }

    getPrioritaIcon(priorita) {
        const icons = {
            'bassa': '🟢',
            'media': '🟡',
            'alta': '🔴'
        };
        return icons[priorita] || '⚪';
    }

    // ===================================
    // POPOLAMENTO FORM
    // ===================================

    populateStep1Form() {
        document.getElementById('wizard-titolo').value = this.wizardData.titolo || '';
        // Ripristina picker cliente
        const wClientId = this.wizardData.cliente_id || '';
        document.getElementById('wizard-cliente-select').value = wClientId;
        if (wClientId) {
            const cache = window._wizardClientiCache || [];
            const c = cache.find(x => x.id === wClientId);
            const nome = c?.ragione_sociale || (c?.nome && c?.cognome ? `${c.nome} ${c.cognome}` : c?.nome) || 'Cliente';
            const lbl = document.getElementById('wizardClientPickerLabel');
            if (lbl) {
                lbl.innerHTML = `<i data-lucide="building-2" class="w-4 h-4 inline mr-2 text-blue-600"></i><span class="text-gray-800 font-semibold">${nome}</span>`;
                lbl.classList.remove('text-gray-400');
                document.getElementById('wizardClientPickerActions')?.classList.remove('hidden');
                if (typeof lucide !== 'undefined') lucide.createIcons();
            }
        } else {
            const lbl = document.getElementById('wizardClientPickerLabel');
            if (lbl) {
                lbl.textContent = 'Seleziona cliente...';
                lbl.classList.add('text-gray-400');
                document.getElementById('wizardClientPickerActions')?.classList.add('hidden');
            }
        }
        document.getElementById('wizard-descrizione').value = this.wizardData.descrizione || '';
        document.getElementById('wizard-priorita').value = this.wizardData.priorita || 'media';
        if (window.syncPriorityBtns) window.syncPriorityBtns('wizard-priorita');
        // Ripristina campi data (singola o intervallo)
        const scadenza = this.wizardData.scadenza || '';
        const dataInizio = this.wizardData.data_inizio || '';
        const scadenzaEl = document.getElementById('wizard-scadenza');
        const dataInizioEl = document.getElementById('wizard-data-inizio');
        if (scadenzaEl) scadenzaEl.value = scadenza;
        if (dataInizioEl) dataInizioEl.value = dataInizio;
        // Se data singola: aggiorna label pulsante
        const isRange = dataInizio && scadenza && dataInizio !== scadenza;
        const dpLbl = document.getElementById('datePickerLabel');
        if (dpLbl && !isRange) {
            if (scadenza) {
                const d = new Date(scadenza + 'T12:00:00');
                const label = d.toLocaleDateString('it-IT', { day: 'numeric', month: 'long', year: 'numeric' });
                dpLbl.innerHTML = `<i data-lucide="calendar-check" class="w-4 h-4 inline mr-2 text-orange-600"></i><span class="text-orange-800 font-semibold">${label}</span>`;
                dpLbl.classList.remove('text-gray-400');
            } else {
                dpLbl.innerHTML = 'Scegli data...';
                dpLbl.classList.add('text-gray-400');
            }
            if (typeof lucide !== 'undefined') lucide.createIcons();
        }
        // Aggiorna il display (range o singola)
        if (typeof window._updateWizardDateDisplay === 'function') window._updateWizardDateDisplay();
        document.getElementById('wizard-categoria').value = this.wizardData.categoria || '';
        document.getElementById('wizard-ora-inizio').value = this.wizardData.ora_inizio || '';
        document.getElementById('wizard-ora-fine').value = this.wizardData.ora_fine || '';
        if (typeof window._renderWizardDaySchedules === 'function') window._renderWizardDaySchedules();
    }

    populateStep2Form() {
        // Mostra sempre il multi-container (dipendenti)
        const multiContainer = document.getElementById('wizard-multi-container');
        multiContainer?.classList.remove('hidden');

        // Ripristina _wizardMultiSelected e preview UI dai dati salvati
        if (this.wizardData.assigned_users?.length > 0) {
            // Synca _wizardMultiSelected con i dati del wizard (filtra voci senza user_id valido)
            window._wizardMultiSelected = this.wizardData.assigned_users
                .filter(u => u && (u.user_id || u.id))
                .map(u => ({
                    id: u.user_id || u.id,
                    nome: u.nome || u.user_id || u.id || '?',
                    cognome: u.cognome || '',
                    ruolo: u.ruolo_assegnazione || ''
                }));

            // Ricostruisce la preview nel container
            const container = document.getElementById('wizard-multi-users-container');
            if (container) {
                container.innerHTML = `
                    <div style="background:white;border:1px solid #ddd6fe;border-radius:12px;padding:12px;">
                        <p style="font-size:13px;font-weight:700;color:#6d28d9;margin-bottom:8px;">
                            ${window._wizardMultiSelected.length} dipendenti selezionati:
                        </p>
                        <div style="display:flex;flex-wrap:wrap;gap:8px;">
                            ${window._wizardMultiSelected.map(u => `
                                <span style="display:flex;align-items:center;gap:6px;background:#ede9fe;color:#5b21b6;padding:4px 10px;border-radius:999px;font-size:13px;font-weight:600;">
                                    <span style="width:22px;height:22px;border-radius:50%;background:linear-gradient(135deg,#8b5cf6,#6366f1);display:flex;align-items:center;justify-content:center;color:white;font-size:11px;font-weight:700;">${String(u.nome||'?').charAt(0)}</span>
                                    ${u.nome}
                                </span>`).join('')}
                        </div>
                        <button onclick="openWizardMultiUserPicker()" style="margin-top:10px;font-size:12px;color:#7c3aed;font-weight:600;text-decoration:underline;background:none;border:none;cursor:pointer;">Modifica selezione</button>
                    </div>`;
            }
        }
    }

    populateStep3Form() {
        this.updateEstimatedHoursFromSchedules();
        document.getElementById('wizard-ore-stimate').value = this.wizardData.ore_stimate || '';

        if (typeof window.refreshWizardComponentsEditor === 'function') {
            window.refreshWizardComponentsEditor();
            return;
        }

        // Ripristina lista componenti selezionati (potrebbero essere già in wizardData da selezione o da edit)
        const container = document.getElementById('wizard-componenti-selezionati');
        if (!container) return;
        const componenti = this.wizardData.componenti || [];
        if (componenti.length === 0) {
            container.innerHTML = `
                <div class="text-center text-gray-400 py-8 border-2 border-dashed border-gray-300 rounded-lg">
                    <p class="text-sm">Nessun componente selezionato</p>
                    <p class="text-xs mt-1">Usa il sistema scanner multiplo per aggiungere componenti</p>
                </div>`;
        } else {
            container.innerHTML = `
                <div class="space-y-2">
                    ${componenti.map(c => `
                        <div class="flex items-center justify-between p-3 bg-purple-50 border-2 border-purple-200 rounded-lg">
                            <div class="flex-1">
                                <p class="font-semibold text-gray-900">${c.nome || c.codice || 'Componente'}</p>
                                <p class="text-sm text-gray-600">${c.codice || ''}</p>
                            </div>
                            <span class="px-3 py-1 bg-purple-600 text-white rounded-lg font-bold">${c.quantita || 1} pz</span>
                        </div>`).join('')}
                </div>
                <p class="text-xs text-gray-400 mt-2 text-center">Clicca "Selezione Rapida" per modificare i componenti</p>`;
        }
    }

    // ===================================
    // SALVATAGGIO DATI FORM
    // ===================================

    saveStep1Data() {
        this.wizardData.titolo = document.getElementById('wizard-titolo').value;
        this.wizardData.cliente_id = document.getElementById('wizard-cliente-select').value; // hidden input
        this.wizardData.descrizione = document.getElementById('wizard-descrizione').value;
        this.wizardData.priorita = document.getElementById('wizard-priorita').value;
        this.wizardData.scadenza = document.getElementById('wizard-scadenza').value;
        this.wizardData.data_inizio = document.getElementById('wizard-data-inizio')?.value || '';
        if (typeof window._collectWizardDaySchedules === 'function') {
            this.wizardData.giornate = window._collectWizardDaySchedules();
        }
        const firstDay = this.wizardData.giornate?.[0];
        this.wizardData.ora_inizio = firstDay?.ora_inizio || (this._editPageMode ? '' : document.getElementById('wizard-ora-inizio')?.value || '');
        this.wizardData.ora_fine = firstDay?.ora_fine || (this._editPageMode ? '' : document.getElementById('wizard-ora-fine')?.value || '');
        this.updateEstimatedHoursFromSchedules();
        this.wizardData.categoria = document.getElementById('wizard-categoria').value;
        // Interventi collegati (gestito da LinkedTasks, ma leggiamo anche l'hidden input)
        const parentInp = document.getElementById('wizard-parent-task-id');
        if (parentInp) this.wizardData.parent_task_id = parentInp.value || null;
        // Progresso (solo in modalità modifica, sezione visibile)
        const progInput = document.getElementById('wizard-task-progress');
        if (progInput && !document.getElementById('wizard-progress-section')?.classList.contains('hidden')) {
            this.wizardData.progresso = parseInt(progInput.value) || 0;
            this.wizardData.note_progresso = document.getElementById('wizard-progress-notes')?.value || null;
        }
    }

    saveStep2Data() {
        // Sempre multi-assegnazione (dipendenti)
        this.wizardData.tipo_assegnazione = 'multi';
        this.wizardData.assigned_user_id = null;
        this.wizardData.assigned_team_id = null;
        // assigned_users viene già gestito da openWizardMultiUserPicker → window._editMultiPickerConfirm
    }

    saveStep3Data() {
        this.updateEstimatedHoursFromSchedules();
        document.getElementById('wizard-ore-stimate').value = this.wizardData.ore_stimate || '';
    }

    updateEstimatedHoursFromSchedules() {
        if (!Array.isArray(this.wizardData.giornate) || this.wizardData.giornate.length === 0) return;
        this.wizardData.ore_stimate = this.wizardData.giornate.reduce((total, giorno) => {
            const [startHour, startMinute] = String(giorno.ora_inizio || '').split(':').map(Number);
            const [endHour, endMinute] = String(giorno.ora_fine || '').split(':').map(Number);
            if (![startHour, startMinute, endHour, endMinute].every(Number.isFinite)) return total;
            const minutes = (endHour * 60 + endMinute) - (startHour * 60 + startMinute);
            const pauseMinutes = giorno.pausa_minuti ?? (giorno.giornata_intera ? 60 : 0);
            return total + Math.max(0, minutes - pauseMinutes) / 60;
        }, 0);
        this.wizardData.ore_stimate = Math.round(this.wizardData.ore_stimate * 100) / 100;
        const hoursInput = document.getElementById('wizard-ore-stimate');
        if (hoursInput) hoursInput.value = this.wizardData.ore_stimate || '';
    }

    saveCurrentStepData() {
        switch(this.currentStep) {
            case 1: this.saveStep1Data(); break;
            case 2: this.saveStep2Data(); break;
            case 3: this.saveStep3Data(); break;
        }
    }

    // ===================================
    // SUBMIT FINALE
    // ===================================

    async submitWizard() {
        console.log('🚀 [WIZARD] submitWizard() chiamato');
        if (this._submitting) return;
        this._submitting = true;
        let editUpdateCompleted = false;
        try {
            if (this._sourceBlockReason) throw new Error(this._sourceBlockReason);
            if (this._createAttempted) throw new Error('Un tentativo è già stato inviato. Chiudi e verifica l’elenco prima di creare di nuovo.');
            if (this._pendingKitId) throw new Error('Il kit non è stato ancora caricato. Riapri i dettagli e riprova.');
            console.log('📝 [WIZARD] Salvando dati step corrente...');
            this.saveCurrentStepData();
            
            console.log('📊 [WIZARD] wizardData completo:', JSON.stringify(this.wizardData, null, 2));

            // Crea la lavorazione
            // Sempre assegnazione multipla (dipendenti)
            let assignedUserId = null;
            const assignedTeamId = this._editPageMode ? this.wizardData.assigned_team_id || null : this._duplicateTeamId || null;
            
            console.log('👥 [WIZARD] Tipo assegnazione: multi (dipendenti)');
            
            // Filtra eventuali assegnazioni senza user_id valido
            if (this.wizardData.assigned_users) {
                this.wizardData.assigned_users = this.wizardData.assigned_users.filter(u => u && (u.user_id || (typeof u === 'string' && u)));
            }

            if (this.wizardData.assigned_users && this.wizardData.assigned_users.length > 0) {
                // Per multi-user, assegna al primo utente (required dal constraint)
                const firstUser = this.wizardData.assigned_users[0];
                assignedUserId = typeof firstUser === 'object' ? firstUser.user_id : firstUser;
                console.log('✅ [WIZARD] Assegnazione dipendenti. Primo utente:', assignedUserId);
                console.log('📋 [WIZARD] Totale dipendenti assegnati:', this.wizardData.assigned_users.length);
            }
            
            const taskData = {
                titolo: this.wizardData.titolo,
                descrizione: this.wizardData.descrizione,
                client_id: this.wizardData.cliente_id,  // ✅ FIX: client_id non cliente_id
                assigned_user_id: assignedUserId,
                assigned_team_id: assignedTeamId,
                priorita: this.wizardData.priorita,
                scadenza: this.wizardData.scadenza,
                ora_inizio: this.wizardData.ora_inizio || null,
                ora_fine: this.wizardData.ora_fine || null,
                giornate_json: this.wizardData.giornate?.length ? JSON.stringify(this.wizardData.giornate) : null,
                categoria: this.wizardData.categoria,
                ore_stimate: this.wizardData.ore_stimate,
                costo_stimato: this.wizardData.costo_stimato,
                stato: this.wizardData.stato || 'da_fare',
                wizard_completed: true,
                progresso: this.wizardData.progresso !== undefined ? this.wizardData.progresso : 0,
                note_progresso: this.wizardData.note_progresso || null,
                parent_task_id: this.wizardData.parent_task_id || null,
                kit_id: this.wizardData.kit_id || null   // ✅ Kit collegato
            };
            if (this.wizardData.id) {
                delete taskData.parent_task_id;
                if (!this._kitChangeRequested) delete taskData.kit_id;
            }

            // Imposta data_inizio: range se diverso da scadenza, altrimenti uguale alla scadenza
            if (this.wizardData.data_inizio && this.wizardData.data_inizio !== this.wizardData.scadenza) {
                taskData.data_inizio = this.wizardData.data_inizio;
            } else {
                taskData.data_inizio = this.wizardData.scadenza || null;
            }

            let task;
            
            // CHECK se è UPDATE o INSERT
            const assignmentsChanged = !this._editPageMode || JSON.stringify(this.wizardData.assigned_users || []) !== this._editOriginalAssignments;
            if (this.wizardData.id) {
                console.log('🔄 [WIZARD] UPDATE task esistente, ID:', this.wizardData.id);
                
                // Prima elimina assegnazioni vecchie
                if (!this._editPageMode) {
                    const { error } = await supabaseClient.from('task_assignments').delete().eq('task_id', this.wizardData.id);
                    if (error) throw error;
                }
                
                const { data: updatedTask, error: updateError } = await supabaseClient
                    .from('tasks')
                    .update(taskData)
                    .eq('id', this.wizardData.id)
                    .select()
                    .single();

                if (updateError) {
                    console.error('❌ [WIZARD] Errore update task:', updateError);
                    throw updateError;
                } else {
                    task = updatedTask;
                }
                console.log('✅ [WIZARD] Task aggiornato con ID:', task.id);
                editUpdateCompleted = this._editPageMode;
                if (this._editPageMode && assignmentsChanged) {
                    const { error } = await supabaseClient.from('task_assignments').delete().eq('task_id', this.wizardData.id);
                    if (error) throw new Error('Dati aggiornati, ma impossibile modificare gli assegnatari: ' + error.message);
                }
                
            } else {
                console.log('💾 [WIZARD] INSERT nuovo task');
                this._createAttempted = true;
                
                const { data: newTask, error: insertError } = await supabaseClient
                    .from('tasks')
                    .insert([taskData])
                    .select()
                    .single();

                if (insertError) {
                    // Se kit_id non esiste ancora, riprova senza (migration non ancora eseguita)
                    if (insertError.code === 'PGRST204' && !taskData.kit_id && taskData.kit_id !== undefined) {
                        console.warn('[WIZARD] Colonna kit_id non trovata — salvo senza kit_id (esegui add-kit-id-to-tasks.sql)');
                        const { kit_id, ...taskDataNoKit } = taskData;
                        const { data: t2, error: e2 } = await supabaseClient.from('tasks').insert([taskDataNoKit]).select().single();
                        if (e2) throw e2;
                        task = t2;
                    } else {
                        console.error('❌ [WIZARD] Errore inserimento task:', insertError);
                        throw insertError;
                    }
                } else {
                    task = newTask;
                }
                console.log('✅ [WIZARD] Task creato con ID:', task.id);
            }

            // Salva assegnazioni dipendenti
            if (assignmentsChanged && this.wizardData.assigned_users && this.wizardData.assigned_users.length > 0) {
                console.log('👥 [WIZARD] Salvando assegnazioni dipendenti...');
                console.log('📊 [WIZARD] Utenti da assegnare:', this.wizardData.assigned_users);
                
                const assignResult = await window.multiUserAssignment.salvaAssegnazioni(
                    task.id,
                    this.wizardData.assigned_users,
                    this.wizardData.ore_stimate || 0
                );
                
                if (!assignResult.success) {
                    console.error('❌ [WIZARD] Errore salvataggio assegnazioni:', assignResult.error);
                    throw new Error((this._editPageMode ? 'Dati aggiornati, ma ' : '') + 'impossibile salvare gli assegnatari: ' + (assignResult.error?.message || assignResult.error));
                } else {
                    console.log('✅ [WIZARD] Assegnazioni dipendenti salvate con successo');
                }
            }

            // Associa componenti se presenti
            if (!this.wizardData.id && this.wizardData.componenti.length > 0) {
                console.log('📦 [WIZARD] Salvando', this.wizardData.componenti.length, 'componenti...');
                
                // In caso di update, elimina prima i vecchi componenti
                if (this.wizardData.id) {
                    await supabaseClient.from('task_components').delete().eq('task_id', task.id);
                }
                
                const componentiData = this.wizardData.componenti.map(c => ({
                    task_id: task.id,
                    component_id: c.prodotto_id,
                    quantita: c.quantita
                }));

                const { error: compError } = await supabaseClient
                    .from('task_components')
                    .insert(componentiData);

                if (compError) {
                    console.error('❌ [WIZARD] Errore componenti:', compError);
                    throw compError;
                } else {
                    console.log('✅ [WIZARD] Componenti salvati con successo');
                }
            }

            // Salva preventivi collegati (multi-preventivo)
            const prevSelezionati = window._preventiviSelezionati || [];
            if (prevSelezionati.length > 0) {
                console.log('📋 [WIZARD] Salvando', prevSelezionati.length, 'preventivi collegati...');
                // Elimina vecchi collegamenti per questo task (in caso di update)
                const { error: prevDeleteError } = await supabaseClient.from('task_preventivi').delete().eq('task_id', task.id);
                if (prevDeleteError) throw prevDeleteError;
                const prevRows = prevSelezionati.map(p => ({ task_id: task.id, preventivo_id: p.id }));
                const { error: prevErr } = await supabaseClient.from('task_preventivi').insert(prevRows);
                if (prevErr) throw prevErr;
                else console.log('✅ [WIZARD] Preventivi collegati salvati');
                // Aggiorna anche preventivo_id singolo (compatibilità)
                const { error: prevUpdateError } = await supabaseClient.from('tasks').update({ preventivo_id: prevSelezionati[0].id }).eq('id', task.id);
                if (prevUpdateError) throw prevUpdateError;
            }

            console.log('🎉 [WIZARD] Lavorazione completata! Mostrando alert...');
            await showWizardAlert(this.wizardData.id ? 'Lavorazione aggiornata con successo!' : 'Lavorazione creata con successo!', 'success');
            if (typeof window.onTaskWizardSaved === 'function') window.onTaskWizardSaved(task);
            
            console.log('🔄 [WIZARD] Chiudendo wizard...');
            this.closeWizard();
            
            console.log('📋 [WIZARD] Ricaricando lista lavorazioni...');
            // Ricarica lista lavorazioni
            if (typeof loadTasks === 'function') {
                loadTasks();
            }
            // Notifica parent (calendario) che una lavorazione è stata salvata
            if (window.parent && window.parent !== window) {
                window.parent.postMessage({ type: 'wizardSaved' }, '*');
            }
            
            console.log('✅ [WIZARD] submitWizard() completato con successo');

        } catch (error) {
            console.error('❌ [WIZARD] Errore critico in submitWizard():', error);
            console.error('❌ [WIZARD] Stack trace:', error.stack);
            const warning = (this._createAttempted || editUpdateCompleted) ? ' Il salvataggio potrebbe essere parziale: verifica la lavorazione prima di riprovare.' : '';
            await showWizardAlert('Errore durante il salvataggio della lavorazione: ' + error.message + warning, 'error');
        } finally {
            this._submitting = false;
        }
    }

    closeWizard() {
        const modal = document.getElementById('task-wizard-modal');
        if (modal) {
            modal.classList.add('hidden');
        }
        this.resetData();
        // Notifica parent se in modalità iframe embedded
        if (window.parent && window.parent !== window) {
            window.parent.postMessage({ type: 'wizardClose' }, '*');
        }
    }

    // ===================================
    // RENDER COMPONENTI SELEZIONATI
    // ===================================

    async renderComponentiSelezionati() {
        const container = document.getElementById('wizard-componenti-selezionati');
        if (!container) return;

        if (!this.wizardData.componenti || this.wizardData.componenti.length === 0) {
            container.innerHTML = `
                <div class="text-center text-gray-400 py-8 border-2 border-dashed border-gray-300 rounded-lg">
                    <i data-lucide="package-open" class="w-12 h-12 mx-auto mb-2 opacity-50"></i>
                    <p class="text-sm">Nessun prodotto selezionato</p>
                    <p class="text-xs mt-1">Clicca il bottone sopra per aggiungere materiali</p>
                </div>
            `;
            lucide.createIcons();
            return;
        }

        // Carica dettagli prodotti
        const productIds = this.wizardData.componenti.map(c => c.prodotto_id);
        const { data: products, error } = await supabaseClient
            .from('components')
            .select('*')
            .in('id', productIds);

        if (error) {
            console.error('Errore caricamento dettagli prodotti:', error);
            return;
        }

        container.innerHTML = `
            <div class="bg-green-50 border border-green-200 rounded-lg p-4">
                <div class="flex items-center justify-between mb-3">
                    <h4 class="font-semibold text-green-900 flex items-center gap-2">
                        <i data-lucide="check-circle" class="w-5 h-5"></i>
                        ${this.wizardData.componenti.length} Prodotti Selezionati
                    </h4>
                    <button onclick="window.productScanner.mostraSelezioneProdotti()"
                            class="text-sm text-blue-600 hover:text-blue-800 font-medium">
                        Modifica
                    </button>
                </div>
                <div class="space-y-2">
                    ${this.wizardData.componenti.map(comp => {
                        const product = products.find(p => p.id === comp.prodotto_id);
                        if (!product) return '';
                        return `
                            <div class="bg-white rounded-lg p-3 flex items-center justify-between">
                                <div class="flex items-center gap-3">
                                    <div class="w-8 h-8 bg-blue-100 rounded flex items-center justify-center">
                                        <i data-lucide="package" class="w-4 h-4 text-blue-600"></i>
                                    </div>
                                    <div>
                                        <div class="font-medium text-sm">${product.nome}</div>
                                        <div class="text-xs text-gray-500">${product.sku || product.codice || ''}</div>
                                    </div>
                                </div>
                                <div class="text-sm font-semibold text-green-700">
                                    x${comp.quantita} ${product.unita_misura || 'pz'}
                                </div>
                            </div>
                        `;
                    }).join('')}
                </div>
            </div>
        `;

        lucide.createIcons();
    }

    // ═══════════════════════════════════════════════════
    // PRELOAD KIT: collega il kit alla lavorazione (riferimento, non componenti)
    // ═══════════════════════════════════════════════════
    async preloadKitComponenti(kitId) {
        try {
            const { data: kit, error } = await supabaseClient
                .from('v_kits_completi')
                .select('id, nome_kit, codice_kit, destinatario_nome, numero_componenti, quantita_totale')
                .eq('id', kitId)
                .single();

            if (error) throw error;
            if (!kit) throw new Error('Kit non trovato.');

            // Salva il riferimento kit (NON i singoli componenti)
            this.wizardData.kit_id     = kit.id;
            this._kitChangeRequested = true;
            this.wizardData.kit_codice = kit.codice_kit;
            this.wizardData.kit_nome   = kit.nome_kit;

            // Aggiorna UI step 3 — mostra badge kit invece dei componenti
            this._renderKitRiferimento(kit);

            console.log(`[Wizard] ✅ Kit collegato: "${kit.nome_kit}" (${kit.codice_kit})`);
        } catch(e) {
            console.error('[Wizard] Errore preload kit:', e);
            throw e;
        }
    }

    _renderKitRiferimento(kit) {
        const container = document.getElementById('wizard-componenti-selezionati');
        if (!container) return;
        const nComp = kit.numero_componenti || 0;
        const nPz   = kit.quantita_totale   || 0;
        container.innerHTML = `
            <div class="bg-teal-50 border-2 border-teal-300 rounded-xl p-4">
                <div class="flex items-start gap-3">
                    <div class="w-11 h-11 bg-teal-100 rounded-xl flex items-center justify-center flex-shrink-0">
                        <i class="fas fa-box text-teal-700 text-lg"></i>
                    </div>
                    <div class="flex-1 min-w-0">
                        <div class="flex items-center gap-2 flex-wrap">
                            <span class="font-bold text-gray-900">${kit.nome_kit || '-'}</span>
                            <span class="font-mono text-xs bg-teal-100 text-teal-800 px-2 py-0.5 rounded-full font-semibold">${kit.codice_kit || ''}</span>
                        </div>
                        <div class="text-xs text-gray-500 mt-0.5">
                            ${kit.destinatario_nome ? `<i class="fas fa-user mr-1"></i>${kit.destinatario_nome} &nbsp;·&nbsp;` : ''}
                            <i class="fas fa-cubes mr-1"></i>${nComp} componenti (${nPz} pz)
                        </div>
                    </div>
                    <button onclick="window.taskWizard._rimuoviKitRiferimento()"
                        class="text-gray-400 hover:text-red-500 transition p-1 flex-shrink-0" title="Rimuovi kit">
                        <i class="fas fa-times"></i>
                    </button>
                </div>
            </div>
        `;
        // Mostra banner info
        const info = document.getElementById('kitPreloadInfo');
        if (info) {
            const span = info.querySelector('span');
            if (span) span.textContent = `Kit "${kit.nome_kit}" (${kit.codice_kit}) collegato alla lavorazione`;
            info.classList.remove('hidden');
        }
    }

    _rimuoviKitRiferimento() {
        this._kitChangeRequested = true;
        this.wizardData.kit_id     = null;
        this.wizardData.kit_codice = null;
        this.wizardData.kit_nome   = null;
        this.renderComponentiSelezionati();
        const info = document.getElementById('kitPreloadInfo');
        if (info) info.classList.add('hidden');
    }

    resetData() {
        this._pendingKitId = null;
        this._kitChangeRequested = false;
        this._duplicateTeamId = null;
        this._sourceBlockReason = null;
        this._editPageMode = false;
        this._editOriginalAssignments = null;
        this._createAttempted = false;
        this.wizardData = {
            titolo: '',
            cliente_id: null,
            descrizione: '',
            priorita: 'media',
            data_inizio: '',
            scadenza: '',
            ora_inizio: '',
            ora_fine: '',
            giornate: [],
            categoria: '',
            tags: [],
            assigned_user_id: null,
            assigned_team_id: null,
            assigned_users: [],
            tipo_assegnazione: 'multi',
            ore_stimate: 0,
            costo_stimato: 0,
            indirizzo_lavoro: '',
            coordinate_gps: null,
            componenti: [],
            progresso: 0,
            note_progresso: null,
            kit_id: null,
            kit_codice: null,
            kit_nome: null
        };
        // Nascondi la sezione progresso (solo per modifica)
        const progSection = document.getElementById('wizard-progress-section');
        if (progSection) progSection.classList.add('hidden');
        // Reset anche la selezione locale dipendenti nel picker
        window._wizardMultiSelected = [];
        if (typeof window._wizardGiornateReset === 'function') window._wizardGiornateReset();
        
        // Reset product scanner
        if (window.productScanner) {
            window.productScanner.reset();
        }
    }

    async renderWizard() {
        // Questa funzione verrà chiamata per creare l'HTML del wizard
        // Verrà implementata nel file HTML
    }
}

// Inizializza wizard globale
window.taskWizard = new TaskWizard();
