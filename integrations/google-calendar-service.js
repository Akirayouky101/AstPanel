const retiredCalendarIntegration = async () => {
    throw new Error('Integrazione calendario esterno disattivata. Usa il calendario interno di AST Panel.');
};

window.GoogleCalendarService = Object.freeze({
    isConfigured: false,
    init: async () => false,
    isSignedIn: () => false,
    signIn: retiredCalendarIntegration,
    createEventFromTask: retiredCalendarIntegration,
    updateEventFromTask: retiredCalendarIntegration,
    deleteEvent: retiredCalendarIntegration,
    saveEventIdToTask: retiredCalendarIntegration,
    syncTask: retiredCalendarIntegration,
    batchSyncTasks: retiredCalendarIntegration
});
