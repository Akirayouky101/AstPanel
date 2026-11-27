/**
 * ⚡ TIMBRATURE SERVICE - Sistema Ottimizzato con Caching
 * 
 * Features:
 * - Caching localStorage per performance
 * - Feedback immediato
 * - Timer real-time con secondi
 * - Calcolo costi automatico
 * - Gestione offline
 */

class TimbratureService {
    constructor() {
        this.supabase = window.supabaseClient;
        this.currentUser = null;
        this.todayTimbratura = null;
        this.monthlyStats = null;
        this.timerInterval = null;
        this.CACHE_KEY = 'timbrature_intervals_v2_cache';
        this.CACHE_DURATION = 5 * 60 * 1000; // 5 minuti
    }

    // ============================================
    // 🚀 CACHING & PERFORMANCE
    // ============================================

    /**
     * Carica dati con caching
     */
    async loadWithCache(key, fetchFunction) {
        const cache = this.getCache();
        const now = Date.now();

        if (cache[key] && (now - cache[key].timestamp) < this.CACHE_DURATION) {
            console.log(`📦 Cache hit for ${key}`);
            return cache[key].data;
        }

        console.log(`🔄 Cache miss for ${key}, fetching...`);
        const data = await fetchFunction();
        this.setCache(key, data);
        return data;
    }

    getCache() {
        try {
            return JSON.parse(localStorage.getItem(this.CACHE_KEY)) || {};
        } catch {
            return {};
        }
    }

    setCache(key, data) {
        const cache = this.getCache();
        cache[key] = {
            data: data,
            timestamp: Date.now()
        };
        localStorage.setItem(this.CACHE_KEY, JSON.stringify(cache));
    }

    clearCache(key = null) {
        if (key) {
            const cache = this.getCache();
            delete cache[key];
            localStorage.setItem(this.CACHE_KEY, JSON.stringify(cache));
        } else {
            localStorage.removeItem(this.CACHE_KEY);
        }
    }

    // ============================================
    // 📊 TIMBRATURA OGGI
    // ============================================

    /**
     * Carica timbratura di oggi
     */
    async loadTodayTimbratura(userId) {
        const today = window.AttendanceUtils.dateKey();
        
        const { data: openShifts, error } = await this.supabase
            .from('timbrature')
            .select(`
                *,
                user:users!timbrature_user_id_fkey(costo_orario)
            `)
            .eq('user_id', userId)
            .not('ora_ingresso', 'is', null)
            .is('ora_uscita', null)
            .neq('stato', 'rejected')
            .order('data', { ascending: false })
            .order('ora_ingresso', { ascending: false });

        if (error) throw error;
        this.openShifts = openShifts || [];
        const data = this.openShifts.find(row => row.id === this.todayTimbratura?.id) ||
            this.openShifts[0] || null;

        const { data: daily, error: dailyError } = await this.supabase
            .from('timbrature_giornaliere').select('*')
            .eq('user_id', userId).eq('giorno', today).eq('stato', 'approved');
        if (dailyError) throw dailyError;
        this.todayHours = daily.reduce((sum, row) => sum + Number(row.ore_giornaliere || 0), 0);

        this.todayTimbratura = data;
        return data;
    }

    /**
     * Timbra ingresso
     */
    async timbraIngresso(userId, gpsData = null) {
        const absence = await window.AttendanceUtils.getCurrentCalendarAbsence(this.supabase, userId);
        if (absence) {
            throw new Error(`Timbratura non richiesta: ${absence.tipo} fino al ${absence.data_fine}.`);
        }

        const instant = new Date();
        const today = window.AttendanceUtils.dateKey(instant);
        const now = window.AttendanceUtils.clock(instant);

        // Feedback immediato (ottimistico)
        const optimisticData = {
            user_id: userId,
            data: today,
            ora_ingresso: now,
            ora_uscita: null,
            tipo: 'normale',
            posizione_gps: gpsData,
            stato: 'approved',
            ore_lavorate: null,
            ingresso_at: instant.toISOString(),
            calcolo_versione: 2,
            pausa_minuti: 0
        };

        const { data, error } = await this.supabase
            .from('timbrature')
            .insert(optimisticData)
            .select(`
                *,
                user:users!timbrature_user_id_fkey(costo_orario)
            `)
            .single();

        if (error) throw error;

        this.todayTimbratura = data;
        this.clearCache();
        
        // 🗺️ Mostra mappa GPS se disponibile
        if (gpsData && gpsData.latitude && gpsData.longitude && window.gpsMapModal) {
            window.gpsMapModal.showConfirmModal(gpsData.latitude, gpsData.longitude, 'ingresso');
        }
        
        return data;
    }

    /**
     * Timbra uscita
     */
    async timbraUscita(timbratureId) {

        // 📍 Ottieni posizione GPS per l'uscita
        let gpsData = {};
        try {
            const gps = await this.getGPS();
            if (gps) {
                gpsData = {
                    posizione_gps_uscita: {
                        latitude: gps.latitude,
                        longitude: gps.longitude,
                        accuratezza: gps.accuracy,
                        timestamp: new Date().toISOString(),
                        indirizzo: null // Verrà aggiunto dopo geocoding se necessario
                    },
                    latitudine_uscita: gps.latitude,
                    longitudine_uscita: gps.longitude
                };
            }
        } catch (err) {
            console.warn('⚠️ GPS non disponibile per uscita:', err.message);
        }

        const { data, error } = await this.supabase
            .from('timbrature')
            .update({ 
                uscita_at: new Date().toISOString(),
                ...gpsData
            })
            .eq('id', timbratureId)
            .is('ora_uscita', null)
            .select(`
                *,
                user:users!timbrature_user_id_fkey(costo_orario)
            `)
            .single();

        if (error) throw error;

        this.todayTimbratura = data;
        this.clearCache();
        
        // 🗺️ Mostra mappa GPS uscita se disponibile
        if (data.posizione_gps_uscita && window.gpsMapModal) {
            const gps = data.posizione_gps_uscita;
            if (gps.latitude && gps.longitude) {
                window.gpsMapModal.showConfirmModal(gps.latitude, gps.longitude, 'uscita');
            }
        }
        
        return data;
    }

    async timbraPausa(timbratureId, fine = false) {
        const field = fine ? 'pausa_fine_at' : 'pausa_inizio_at';
        let query = this.supabase.from('timbrature')
            .update({ [field]: new Date().toISOString() })
            .eq('id', timbratureId).is('ora_uscita', null).is('pausa_fine', null);
        query = fine ? query.not('pausa_inizio', 'is', null) : query.is('pausa_inizio', null);
        const { data, error } = await query.select('*').single();
        if (error) throw error;
        this.todayTimbratura = data;
        this.clearCache();
        return data;
    }

    // ============================================
    // ⏱️ TIMER REAL-TIME
    // ============================================

    /**
     * Calcola ore lavorate in tempo reale (con secondi!)
     */
    calculateLiveHours(oraIngresso) {
        if (!oraIngresso) return { hours: 0, minutes: 0, seconds: 0, total: 0 };

        const ingressoTime = new Date(oraIngresso);
        if (!Number.isFinite(ingressoTime.getTime())) throw new Error('Data di ingresso non valida');
        const breakMs = this.todayTimbratura
            ? window.AttendanceUtils.breakMilliseconds(this.todayTimbratura) : 0;
        const diffMs = Math.max(0, Date.now() - ingressoTime - breakMs);
        const totalSeconds = Math.floor(diffMs / 1000);
        const totalMinutes = Math.floor(totalSeconds / 60);
        const totalHours = Math.floor(totalMinutes / 60);

        return {
            hours: totalHours,
            minutes: totalMinutes % 60,
            seconds: totalSeconds % 60,
            total: totalSeconds / 3600,
            formatted: `${totalHours}:${String(totalMinutes % 60).padStart(2, '0')}:${String(totalSeconds % 60).padStart(2, '0')}`
        };
    }

    /**
     * Avvia timer live
     */
    startLiveTimer(oraIngresso, updateCallback) {
        this.stopLiveTimer();
        
        updateCallback(this.calculateLiveHours(oraIngresso));
        
        this.timerInterval = setInterval(() => {
            const time = this.calculateLiveHours(oraIngresso);
            updateCallback(time);
        }, 1000); // Aggiorna ogni secondo!
    }

    /**
     * Ferma timer
     */
    stopLiveTimer() {
        if (this.timerInterval) {
            clearInterval(this.timerInterval);
            this.timerInterval = null;
        }
    }

    // ============================================
    // 💰 CALCOLO COSTI
    // ============================================

    /**
     * Calcola costo giornaliero
     */
    calculateDailyCost(oreLavorate, costoOrario) {
        if (!oreLavorate || !costoOrario) return 0;
        return (parseFloat(oreLavorate) * parseFloat(costoOrario)).toFixed(2);
    }

    /**
     * Calcola costo in tempo reale
     */
    calculateLiveCost(oraIngresso, costoOrario) {
        const time = this.calculateLiveHours(oraIngresso);
        return this.calculateDailyCost(time.total, costoOrario);
    }

    // ============================================
    // 📈 STATISTICHE MENSILI
    // ============================================

    /**
     * Carica statistiche mese con caching
     */
    async loadMonthlyStats(userId) {
        return await this.loadWithCache(`monthly_${userId}_${window.AttendanceUtils.dateKey().slice(0, 7)}`, async () => {
            const today = window.AttendanceUtils.dateKey();
            const startOfMonth = `${today.slice(0, 7)}-01`;
            const endOfMonth = `${today.slice(0, 7)}-${new Date(Number(today.slice(0, 4)), Number(today.slice(5, 7)), 0).getDate()}`;

            const { data, error } = await this.supabase
                .from('timbrature_giornaliere')
                .select(`
                    *
                `)
                .eq('user_id', userId)
                .gte('giorno', startOfMonth)
                .lte('giorno', endOfMonth)
                .eq('stato', 'approved');

            if (error) throw error;

            // Calcola statistiche
            const stats = {
                oreOrdinarie: 0,
                oreStraordinarie: 0,
                oreFestive: 0,
                oreNotturne: 0,
                oreNotturneFestive: 0,
                intervalliDaVerificare: 0,
                oreDaVerificare: 0,
                giorniFerie: 0,
                giorniPermessi: 0,
                totaleOre: 0,
                costoTotale: 0,
                costoOrario: data[0]?.user?.costo_orario || this.currentUser?.costo_orario || 0,
                timbrature: data
            };

            const breakdown = window.AttendanceUtils.hoursBreakdown(
                data.map(window.AttendanceUtils.dailyRecord)
            );
            stats.oreOrdinarie = breakdown.ordinary;
            stats.oreStraordinarie = breakdown.overtime;
            stats.oreFestive = breakdown.holiday;
            stats.oreNotturne = breakdown.night;
            stats.oreNotturneFestive = breakdown.holidayNight;
            stats.intervalliDaVerificare = breakdown.unverified;
            stats.oreDaVerificare = breakdown.unverifiedHours;
            stats.totaleOre = breakdown.total;

            data.forEach(t => {
                if (t.tipo === 'ferie') {
                    stats.giorniFerie++;
                } else if (t.tipo === 'permesso') {
                    stats.giorniPermessi++;
                }

                const ore = Number(t.ore_giornaliere || 0);
                stats.costoTotale += parseFloat(this.calculateDailyCost(ore, stats.costoOrario));
            });

            this.monthlyStats = stats;
            return stats;
        });
    }

    // ============================================
    // 📍 GPS
    // ============================================

    /**
     * Ottieni posizione GPS
     */
    async getGPS() {
        return new Promise((resolve) => {
            if (!navigator.geolocation) {
                console.warn('⚠️ Geolocation API non disponibile');
                resolve(null);
                return;
            }

            console.log('📍 Richiesta posizione GPS...');
            
            // Opzioni ottimizzate per iOS
            const options = {
                enableHighAccuracy: true,  // ✅ Forza GPS invece di WiFi/Cell
                timeout: 10000,            // ✅ 10s timeout (iOS a volte è lento)
                maximumAge: 0              // ✅ Non usare cache, posizione fresca
            };

            navigator.geolocation.getCurrentPosition(
                (position) => {
                    console.log('✅ GPS ottenuto:', position.coords);
                    resolve({
                        latitude: position.coords.latitude,
                        longitude: position.coords.longitude,
                        accuracy: position.coords.accuracy
                    });
                },
                (error) => {
                    console.error('❌ Errore GPS:', error.code, error.message);
                    // Codici errore:
                    // 1 = PERMISSION_DENIED
                    // 2 = POSITION_UNAVAILABLE  
                    // 3 = TIMEOUT
                    if (error.code === 1) {
                        alert('⚠️ Permesso GPS negato. Vai in Impostazioni > Safari > Posizione e abilita.');
                    }
                    resolve(null);
                },
                options
            );
        });
    }

    // ============================================
    // 🔔 NOTIFICHE
    // ============================================

    /**
     * Richiedi permesso notifiche
     */
    async requestNotificationPermission() {
        if ('Notification' in window && Notification.permission === 'default') {
            await Notification.requestPermission();
        }
    }

    /**
     * Invia notifica browser
     */
    sendNotification(title, body) {
        if (window.ZGFirebase?.enabled()) return;
        if ('Notification' in window && Notification.permission === 'granted') {
            new Notification(title, {
                body: body,
                icon: '/icons/icon-192x192.png',
                badge: '/icons/icon-192x192.png'
            });
        }
    }

    /**
     * Alert promemoria uscita (dopo 8+ ore)
     */
    checkOvertimeAlert(oraIngresso) {
        const time = this.calculateLiveHours(oraIngresso);
        
        if (time.hours >= 8 && time.minutes === 0 && time.seconds === 0) {
            this.sendNotification(
                '⏰ Promemoria Uscita',
                `Hai lavorato ${time.hours} ore. Ricordati di timbrare l'uscita!`
            );
        }
    }

    // ============================================
    // 📊 STATISTICHE AVANZATE
    // ============================================

    /**
     * Ottieni trend settimanale
     */
    async getWeeklyTrend(userId) {
        const today = new Date();
        const startOfWeek = new Date(today.setDate(today.getDate() - today.getDay()));
        const startDate = startOfWeek.toISOString().split('T')[0];

        const { data, error } = await this.supabase
            .from('timbrature_giornaliere')
            .select('giorno, ore_giornaliere')
            .eq('user_id', userId)
            .gte('giorno', startDate)
            .eq('stato', 'approved')
            .order('giorno', { ascending: true });

        if (error) throw error;

        return data.reduce((acc, t) => {
            const dayName = new Date(t.giorno).toLocaleDateString('it-IT', { weekday: 'short' });
            acc[dayName] = (acc[dayName] || 0) + Number(t.ore_giornaliere || 0);
            return acc;
        }, {});
    }
}

// Inizializza globalmente
window.TimbratureService = TimbratureService;

// Auto-init
document.addEventListener('DOMContentLoaded', () => {
    if (window.supabaseClient) {
        window.timbratureService = new TimbratureService();
        console.log('✅ TimbratureService initialized with caching & real-time timer');
    }
});
