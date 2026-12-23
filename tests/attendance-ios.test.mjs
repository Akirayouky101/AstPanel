import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('iOS monthly request preserves both date bounds in the actual Swift URL', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const load = service.slice(service.indexOf('    func loadAttendance('), service.indexOf('    func loadCommunications('));
    const restURL = service.slice(service.indexOf('    private func restURL('), service.indexOf('    private func rawGet('));
    const formatter = service.slice(service.indexOf('private extension DateFormatter {'), service.indexOf('    static let isoDay:'));
    const source = `
import Foundation
struct EmployeeSession {}
struct EmployeeAttendance: Decodable {}
enum SupabaseConfiguration {
    static let baseURL = URL(string: "https://example.test")!
}
final class AttendanceQueryProbe {
    var capturedURL: URL?
${load}
${restURL}
    private func get<T: Decodable>(_ table: String, query: [URLQueryItem], session active: EmployeeSession) async throws -> T {
        capturedURL = restURL(table, query: query)
        return try JSONDecoder().decode(T.self, from: Data("[]".utf8))
    }
}
${formatter}
}
let probe = AttendanceQueryProbe()
for (month, lastDay) in [
    ("2026-10-01", "2026-10-31"),
    ("2026-09-01", "2026-09-30"),
    ("2026-12-01", "2026-12-31"),
    ("2028-02-01", "2028-02-29")
] {
    let date = DateFormatter.attendanceDay.date(from: month)!
    _ = try await probe.loadAttendance(employeeID: "employee-1", month: date, session: EmployeeSession())
    let url = probe.capturedURL!
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
    precondition(url.path == "/rest/v1/timbrature_giornaliere")
    precondition(items.filter { $0.name == "user_id" }.map { $0.value } == ["eq.employee-1"])
    precondition(items.filter { $0.name == "giorno" }.map { $0.value } == ["gte.\\(month)", "lte.\\(lastDay)"])
}
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS monthly hours summary matches Android approval, categories and daily accounting', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeAttendance:'), service.indexOf('struct EmployeeCalendarAbsence:'));
    const breakdown = readFileSync(new URL('../ASTIOS/ASTPanel/Models/AttendanceBreakdown.swift', import.meta.url), 'utf8');
    const source = `
import Foundation
${breakdown}
${model}
func entry(_ id: String, type: String, status: String, hours: Double, date: String = "2026-11-01",
           day: String? = nil, daily: Double? = nil, checkIn: String? = nil, checkOut: String? = nil,
           startedAt: String? = nil, endedAt: String? = nil) throws -> EmployeeAttendance {
    var values: [String:Any] = ["id":id,"data":date,"tipo":type,"stato":status,"ore_lavorate":hours]
    if let day { values["giorno"] = day }
    if let daily { values["ore_giornaliere"] = daily }
    if let checkIn { values["ora_ingresso"] = checkIn }
    if let checkOut { values["ora_uscita"] = checkOut }
    if let startedAt { values["ingresso_at"] = startedAt }
    if let endedAt { values["uscita_at"] = endedAt }
    return try JSONDecoder().decode(EmployeeAttendance.self, from:JSONSerialization.data(withJSONObject:values))
}
let entries = try [
    entry("morning",type:"normale",status:"approved",hours:8,date:"2026-11-02",day:"2026-11-02",daily:8,
          checkIn:"08:00",checkOut:"16:00",startedAt:"2026-11-02T07:00:00Z",endedAt:"2026-11-02T15:00:00Z"),
    entry("evening",type:"straordinario",status:"approvato",hours:1.5,date:"2026-11-02",day:"2026-11-02",daily:1.5,
          checkIn:"17:00",checkOut:"18:30",startedAt:"2026-11-02T16:00:00Z",endedAt:"2026-11-02T17:30:00Z"),
    entry("night",type:"normale",status:"approved",hours:2,day:"2026-11-01",daily:2,
          checkIn:"22:00",checkOut:"00:00",startedAt:"2026-11-01T21:00:00Z",endedAt:"2026-11-01T23:00:00Z"),
    entry("pending",type:"normale",status:"pending",hours:100),
    entry("rejected",type:"straordinario",status:"rejected",hours:100),
    entry("leave",type:"ferie",status:"approved",hours:8),
    entry("permit",type:"permesso",status:"approved",hours:2),
    entry("pending-leave",type:"ferie",status:"pending",hours:8),
    entry("mutua",type:"malattia",status:"approved",hours:8)
]
let summary = EmployeeAttendanceSummary(entries)
precondition(summary.ordinaryHours == 8)
precondition(summary.overtimeHours == 1.5)
precondition(summary.festiveHours == 2)
precondition(summary.nightHours == 2)
precondition(summary.festiveNightHours == 2)
precondition(summary.totalHours == 11.5)
precondition(summary.leaveDays == 2)
precondition(entries[3].approvalLabel == "In attesa")
precondition(entries[4].approvalLabel == "Rifiutata")
precondition(entries[0].approvalLabel == "Approvata")
let empty = EmployeeAttendanceSummary([])
precondition(empty.totalHours == 0 && empty.leaveDays == 0)
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
    const views = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeViews.swift', import.meta.url), 'utf8');
    for (const label of ['Riepilogo approvato', 'Ore ordinarie', 'Straordinarie', 'Ore festive',
        'Ore notturne · 22:00–06:00', 'Permessi / ferie', 'Totale ore',
        'Dettaglio mensile', 'Registro timbrature approvate e in attesa']) {
        assert.ok(views.includes(label), label);
    }
    const history = views.slice(views.indexOf('private struct EmployeeAttendanceHistoryView:'), views.indexOf('private struct EmployeeAttendanceMonthSummary:'));
    assert.ok(history.indexOf('EmployeeAttendancePanel()') < history.indexOf('HStack {'));
    assert.ok(history.indexOf('shiftMonth(-1)') < history.indexOf('EmployeeAttendanceMonthSummary('));
    assert.ok(history.includes('.task(id: month)'));
    assert.ok(history.includes('await store.loadAttendanceHistory(month: month)'));
});

test('iOS autumn intro timing matches Android logo, label, backdrop and exit keyframes', () => {
    const intro = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeIntroView.swift', import.meta.url), 'utf8');
    const timing = intro.slice(intro.indexOf('struct EmployeeIntroTiming'), intro.indexOf('struct EmployeeIntroView'));
    const source = `
import Foundation
${timing}
precondition(EmployeeIntroTiming.duration == 3.5)
let initial = EmployeeIntroTiming(progress:0)
precondition(initial.logoReveal < 0.000001)
precondition(initial.labelOpacity == 0)
precondition(initial.logoScale >= 0.88 && initial.logoScale < 0.881)
precondition(initial.contentOpacity == 0)
precondition(initial.opacity == 1)
precondition(initial.seasonOpacity == 0)
precondition(abs(initial.backdropScale - 1.02) < 0.000001)
precondition(abs(EmployeeIntroTiming(progress:0.16).seasonOpacity - 0.5) < 0.000001)
let label = EmployeeIntroTiming(progress:0.28)
precondition(abs(label.labelOpacity - 0.5) < 0.000001)
let middle = EmployeeIntroTiming(progress:0.32)
precondition(abs(middle.logoReveal - 0.775561) < 0.00001)
let revealed = EmployeeIntroTiming(progress:0.75)
precondition(revealed.logoReveal > 0.99999)
precondition(revealed.lineReveal > 0.99999)
precondition(revealed.backdropReveal > 0.99999)
precondition(abs(revealed.backdropScale - 1) < 0.000001)
precondition(revealed.seasonScale == 1)
let fading = EmployeeIntroTiming(progress:0.925)
precondition(abs(fading.opacity - 0.5) < 0.000001)
precondition(abs(fading.contentOpacity - 0.5) < 0.000001)
precondition(EmployeeIntroTiming(progress:1).opacity == 0)
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
    assert.ok(intro.includes('Image("autumn_intro")'));
    assert.ok(intro.includes('.scaleEffect(reduceMotion ? 1 : timing.backdropScale)'));
    assert.ok(intro.includes('frame(width: 6, height: 6)'));
});

test('Android and iOS share identical autumn artwork, brown tokens and accessible contrast', () => {
    const androidRoot = new URL('../AndroidApp/app/src/main/', import.meta.url);
    const iosRoot = new URL('../ASTIOS/ZGDipendenti/', import.meta.url);
    const design = readFileSync(new URL('java/it/zgimpianti/dipendenti/EmployeeDesign.kt', androidRoot), 'utf8');
    const views = readFileSync(new URL('Sources/EmployeeViews.swift', iosRoot), 'utf8');
    const palette = views.slice(views.indexOf('enum EmployeePalette'), views.indexOf('private struct AssignedVehicleHomeCard'));
    const tokens = [
        ['Primary', 'accent', '75472F'], ['PrimarySoft', 'accentSoft', 'F1E2D3'],
        ['PrimaryBright', 'accentBright', 'E8C5A3'], ['Ink', 'ink', '30251F'],
        ['Muted', 'muted', '78685C'], ['Canvas', 'canvas', 'F8F3ED'], ['Line', 'line', 'E5D9CD']
    ];
    for (const [androidName, iosName, hex] of tokens) {
        const declaration = design.slice(design.indexOf(`val ${androidName} =`)).split(/\n    val /)[0];
        assert.ok(declaration.includes(`Color(0xFF${hex})`), androidName);
        const components = hex.match(/../g).map(value => parseInt(value, 16));
        assert.ok(palette.includes(`static let ${iosName} = Color(red: ${components[0]} / 255, green: ${components[1]} / 255, blue: ${components[2]} / 255)`), iosName);
    }
    assert.ok(design.includes('ActiveSeasonalTheme = SeasonalTheme.AUTUMN'));
    const reference = readFileSync(new URL('../assets/mobile/autumn-intro.png', import.meta.url));
    assert.equal(reference.readUInt32BE(16), 840);
    assert.equal(reference.readUInt32BE(20), 1720);
    assert.deepEqual(readFileSync(new URL('res/drawable-nodpi/autumn_intro.png', androidRoot)), reference);
    assert.deepEqual(readFileSync(new URL('Assets.xcassets/autumn_intro.imageset/autumn_intro.png', iosRoot)), reference);
    const intro = readFileSync(new URL('java/it/zgimpianti/dipendenti/AppIntro.kt', androidRoot), 'utf8');
    assert.ok(intro.includes('AppIntroEdition.AUTUMN -> AutumnBackdrop(value)'));
    assert.ok(intro.includes('1.02f - .02f * reveal'));
    assert.ok(intro.includes('"AUTUNNO"'));
    const luminance = hex => hex.match(/../g).map(value => parseInt(value, 16) / 255)
        .map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4)
        .reduce((sum, value, index) => sum + value * [0.2126, 0.7152, 0.0722][index], 0);
    const contrast = (a, b) => {
        const values = [luminance(a), luminance(b)].sort((x, y) => y - x);
        return (values[0] + 0.05) / (values[1] + 0.05);
    };
    for (const [foreground, background] of [['75472F', 'FFFFFF'], ['75472F', 'F1E2D3'], ['30251F', 'E8C5A3'], ['78685C', 'F8F3ED']]) {
        assert.ok(contrast(foreground, background) >= 4.5, `${foreground}/${background} must meet WCAG AA`);
    }
});

test('iOS app icon uses the Android ZG lightning artwork at opaque Apple-required resolution', () => {
    const iconURL = new URL('../ASTIOS/ZGDipendenti/Assets.xcassets/AppIcon.appiconset/AppIcon.png', import.meta.url);
    const icon = readFileSync(iconURL);
    assert.equal(icon.readUInt32BE(16), 1024);
    assert.equal(icon.readUInt32BE(20), 1024);
    const referenceURL = new URL('../AndroidApp/app/src/main/res/drawable-nodpi/zg_launcher_artwork.png', import.meta.url);
    const expected = spawnSync('magick', [fileURLToPath(referenceURL), '-resize', '1024x1024',
        '-background', 'white', '-alpha', 'remove', '-alpha', 'off', '-depth', '8', 'rgb:-'],
        { maxBuffer: 4 * 1024 * 1024 });
    const actual = spawnSync('magick', [fileURLToPath(iconURL), '-depth', '8', 'rgb:-'],
        { maxBuffer: 4 * 1024 * 1024 });
    assert.equal(expected.status, 0, expected.stderr.toString());
    assert.equal(actual.status, 0, actual.stderr.toString());
    assert.deepEqual(actual.stdout, expected.stdout);
    const alpha = spawnSync('sips', ['-g', 'hasAlpha', fileURLToPath(iconURL)], { encoding: 'utf8' });
    assert.equal(alpha.status, 0, alpha.stderr);
    assert.ok(alpha.stdout.includes('hasAlpha: no'));
});

test('iOS push entitlement is wired into both signing configurations and project generation', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/', import.meta.url);
    const entitlementPath = new URL('ZGDipendenti.entitlements', root);
    const result = spawnSync('plutil', ['-extract', 'aps-environment', 'raw', fileURLToPath(entitlementPath)],
        { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), 'development');
    const project = readFileSync(new URL('ZGDipendenti.xcodeproj/project.pbxproj', root), 'utf8');
    assert.equal((project.match(/CODE_SIGN_ENTITLEMENTS = ZGDipendenti.entitlements;/g) ?? []).length, 2);
    assert.ok(project.includes('com.apple.Push = {'));
    const spec = readFileSync(new URL('project.yml', root), 'utf8');
    assert.ok(spec.includes('path: ZGDipendenti.entitlements'));
    assert.ok(spec.includes('aps-environment: development'));
});

test('iOS home quick actions navigate directly and vehicles load independently', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/Sources/', import.meta.url);
    const views = readFileSync(new URL('EmployeeViews.swift', root), 'utf8');
    const today = views.slice(views.indexOf('private struct EmployeeTodayView:'), views.indexOf('private struct EmployeeAttendancePanel:'));
    assert.ok(today.includes('EmployeeQuickAction(title: "Mezzi", symbol: "car.fill") { openService(.vehicles) }'));
    assert.ok(today.includes('NavigationStack(path: $servicePath)'));
    assert.ok(today.includes('.navigationDestination(for: EmployeeServiceRoute.self)'));
    assert.ok(today.includes('case .vehicles: EmployeeVehiclesView()'));
    assert.ok(today.includes('servicePath.append(route)'));
    assert.ok(!today.includes('selection = .services'));
    const vehicles = views.slice(views.indexOf('private struct EmployeeVehiclesView:'), views.indexOf('struct SectionTitle:'));
    assert.ok(!vehicles.includes('NavigationStack'));
    assert.ok(vehicles.includes('.toolbar(.visible, for: .navigationBar)'));
    assert.ok(vehicles.includes('.task { _ = await store.refreshVehicles() }'));
    assert.ok(vehicles.includes('.refreshable { _ = await store.refreshVehicles() }'));
    assert.ok(vehicles.includes('store.vehicleError'));
    assert.ok(vehicles.includes('.disabled(store.isSaving)'));
    const returnButton = vehicles.slice(vehicles.indexOf('Button("Restituisci")'), vehicles.indexOf('} else if vehicle.status'));
    const takeButton = vehicles.slice(vehicles.indexOf('Button("Prendi in carico")'), vehicles.indexOf('.scrollContentBackground'));
    assert.ok(returnButton.includes('.confirmationDialog'));
    assert.ok(returnButton.includes('returningVehicle?.id == vehicle.id'));
    assert.ok(returnButton.includes('store.finishVehicle(vehicle)'));
    assert.ok(takeButton.includes('.confirmationDialog'));
    assert.ok(takeButton.includes('selectedVehicle?.id == vehicle.id'));
    assert.ok(takeButton.includes('store.takeVehicle(vehicle)'));
    assert.ok(!vehicles.slice(vehicles.indexOf('.scrollContentBackground')).includes('.confirmationDialog'));
});

test('iOS services navigation uses heterogeneous paths without nested module stacks', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/Sources/', import.meta.url);
    const views = readFileSync(new URL('EmployeeViews.swift', root), 'utf8');
    assert.ok(views.includes('@State private var servicesPath = NavigationPath()'));
    assert.ok(views.includes('@Binding var path: NavigationPath'));
    assert.ok(!views.includes('EmployeeQuickService'));
    assert.ok(!views.includes('[EmployeeServiceRoute]'));
    for (const [start, end] of [
        ['private struct EmployeeCalendarView:', 'private struct EmployeeAttendanceHistoryView:'],
        ['private struct EmployeeAttendanceHistoryView:', 'private extension DateFormatter'],
        ['private struct EmployeeRequestsView:', 'private var requestForm:'],
        ['private struct EmployeeProfileView:', 'private struct EmployeeLogoutButton:']
    ]) {
        const module = views.slice(views.indexOf(start), views.indexOf(end, views.indexOf(start)));
        assert.ok(!module.includes('NavigationStack'), `${start} must use its caller's navigator`);
    }
    for (const file of ['EmployeeDeliveryView.swift', 'EmployeeVerificationsView.swift', 'EmployeeInternalCommunicationsView.swift']) {
        const source = readFileSync(new URL(file, root), 'utf8');
        const body = source.slice(source.indexOf('var body: some View {'));
        assert.ok(body.trimStart().startsWith('var body: some View {\n        Group {'), file);
    }
});

test('iOS requests FCM tokens only after Apple supplies the APNs token', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/Sources/', import.meta.url);
    const push = readFileSync(new URL('EmployeePushNotifications.swift', root), 'utf8');
    const store = readFileSync(new URL('EmployeeAppStore.swift', root), 'utf8');
    const app = readFileSync(new URL('ZGDipendentiApp.swift', root), 'utf8');
    const completion = store.slice(store.indexOf('func completePushRegistration()'), store.indexOf('func registerPushToken('));
    assert.ok(completion.indexOf('guard EmployeePushCenter.shared.hasAPNsToken') < completion.indexOf('.registrationToken()'));
    assert.ok(push.indexOf('Messaging.messaging().apnsToken = deviceToken') < push.indexOf('post(name: .employeeAPNsReady'));
    assert.ok(app.includes('publisher(for: .employeeAPNsReady)'));
    assert.ok(app.includes('await store.completePushRegistration()'));
});

test('iOS task calendar decodes stored JSON text and native arrays without hiding malformed data', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeTask:'), service.indexOf('struct EmployeeCommunication:'));
    const formatters = service.slice(service.indexOf('private extension DateFormatter {'));
    const errors = service.slice(service.indexOf('func employeeResponseDecodingMessage('), service.indexOf('enum EmployeeServiceError'));
    const source = `
import Foundation
${model}
${formatters}
${errors}
func task(_ days: Any? = nil) throws -> EmployeeTask {
    var values: [String:Any] = ["id":"task","titolo":"Lavorazione","data_inizio":"2026-11-09","scadenza":"2026-11-13"]
    if let days { values["giornate_json"] = days }
    return try JSONDecoder().decode(EmployeeTask.self, from:JSONSerialization.data(withJSONObject:values))
}
let days = [["data":"2026-11-10"],["data":"2026-11-12"]]
let text = String(data:try JSONSerialization.data(withJSONObject:days), encoding:.utf8)!
let stored = try task(text)
let native = try task(days)
precondition(stored.calendarDates == ["2026-11-10","2026-11-12"])
precondition(native.calendarDates == stored.calendarDates)
precondition(stored.plannedDays?.count == 2)
let returnValues: [String:Any] = ["id":"return","titolo":"Rientro","data_inizio":"2026-11-10",
    "scadenza":"2026-11-10","parent_task_id":"main","ora_inizio":"09:00:00","ora_fine":"11:30:00"]
let returnTask = try JSONDecoder().decode(EmployeeTask.self, from: JSONSerialization.data(withJSONObject:returnValues))
precondition(returnTask.parentTaskID == "main")
precondition(returnTask.plannedTime == "09:00 – 11:30")
let rootTask = try task()
precondition(rootTask.parentTaskID == nil)
for value: Any? in [nil, NSNull(), "[]", [] as [String]] {
    let result = try task(value)
    precondition(result.calendarDates.count == 5)
}
for invalid: Any in ["not-json", "{}", "[{}]", 42, ["bad":"shape"]] {
    do {
        _ = try task(invalid)
        preconditionFailure("Malformed calendar data must remain an explicit error")
    } catch let error as DecodingError {
        let message = employeeResponseDecodingMessage(error, resource:"tasks")
        precondition(message.contains("tasks"))
        precondition(message.contains("giornate_json"))
        precondition(!message.contains("not-json"))
    }
}
print("PASS: task calendar storage formats and safe decoding diagnostics")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS official logos resolve through the image catalog registered in Xcode', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/', import.meta.url);
    for (const name of ['zg_official_logo', 'zg_official_logo_transparent']) {
        const imageSet = new URL(`Assets.xcassets/${name}.imageset/`, root);
        const contents = JSON.parse(readFileSync(new URL('Contents.json', imageSet), 'utf8'));
        assert.equal(contents.images.length, 1);
        assert.equal(contents.images[0].idiom, 'universal');
        const image = readFileSync(new URL(contents.images[0].filename, imageSet));
        const reference = readFileSync(new URL(`../../AndroidApp/app/src/main/res/drawable-nodpi/${name}.png`, root));
        assert.deepEqual(image, reference, 'iOS must use the same official logo as Android');
    }
    const project = readFileSync(new URL('ZGDipendenti.xcodeproj/project.pbxproj', root), 'utf8');
    assert.ok(project.includes('Assets.xcassets in Resources'));
    assert.ok(project.includes('EmployeeIntroView.swift in Sources'));
    const spec = readFileSync(new URL('project.yml', root), 'utf8');
    assert.ok(spec.includes('- path: Assets.xcassets'));
});

test('iOS notification taps survive startup and are consumed once', () => {
    const push = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeePushNotifications.swift', import.meta.url), 'utf8');
    const methods = push.slice(push.indexOf('    func receiveAction('), push.indexOf('    private let snoozeActionID'));
    const source = `
import Foundation
extension Notification.Name {
    static let employeePushAction = Notification.Name("employeePushAction")
}
class PushQueue {
    private var pendingAction: [AnyHashable: Any]?
${methods}
}
let queue = PushQueue()
let info: [AnyHashable: Any] = ["action":"open","payload":["type":"task"]]
queue.receiveAction(info)
precondition(queue.consumePendingAction()?["action"] as? String == "open")
precondition(queue.consumePendingAction() == nil)
var count = 0
let observer = NotificationCenter.default.addObserver(forName:.employeePushAction, object:nil, queue:nil) { _ in
    if queue.consumePendingAction() != nil { count += 1 }
}
queue.receiveAction(info)
precondition(count == 1)
precondition(queue.consumePendingAction() == nil)
NotificationCenter.default.removeObserver(observer)
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS attendance decoding, midnight, DST and multiple daily rows', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/Sources/', import.meta.url);
    const service = readFileSync(new URL('EmployeeSupabaseService.swift', root), 'utf8');
    const store = readFileSync(new URL('EmployeeAppStore.swift', root), 'utf8');
    const breakdown = readFileSync(new URL('../ASTIOS/ASTPanel/Models/AttendanceBreakdown.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeAttendance:'), service.indexOf('struct EmployeeTask:'));
    const state = store.slice(store.indexOf('enum EmployeeShiftState'), store.indexOf('@MainActor'));
    const source = `
import Foundation
${breakdown}
${model}
${state}
func entry(_ values: [String: Any]) throws -> EmployeeAttendance {
    try JSONDecoder().decode(EmployeeAttendance.self, from: JSONSerialization.data(withJSONObject: values))
}
let formatter = ISO8601DateFormatter()
for value in ["08:15", "08:15:23", "08:15:23.123456"] {
    precondition(EmployeeAttendance.clockLabel(value) == "08:15")
}
precondition(EmployeeAttendance.clockLabel(nil) == "")
precondition(EmployeeAttendance.clockLabel("00:00:59.999999") == "00:00")
let night = try entry(["id":"night","data":"2026-10-27","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-10-27T19:00:00.000+00:00","calcolo_versione":2])
precondition(night.elapsedHours(at: formatter.date(from:"2026-10-28T01:00:00Z")!) == 6)
precondition(EmployeeShiftState(night) == .working)
let fall = try entry(["id":"fall","data":"2026-10-24","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-10-24T18:00:00Z","calcolo_versione":2])
precondition(fall.elapsedHours(at: formatter.date(from:"2026-10-25T03:00:00Z")!) == 9)
let spring = try entry(["id":"spring","data":"2026-03-28","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-03-28T19:00:00Z","calcolo_versione":2])
precondition(spring.elapsedHours(at: formatter.date(from:"2026-03-29T02:00:00Z")!) == 7)
let pause = try entry(["id":"pause","data":"2026-10-31","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-10-31T19:00:00Z","calcolo_versione":2,
    "pausa_inizio":"23:45:00","pausa_inizio_at":"2026-10-31T22:45:00Z"])
precondition(EmployeeShiftState(pause) == .onBreak)
precondition(pause.elapsedHours(at: formatter.date(from:"2026-11-01T00:15:00Z")!) == 3.75)
precondition(pause.elapsedHours(at: formatter.date(from:"2026-11-01T00:45:00Z")!) == 3.75)
let resumed = try entry(["id":"pause","data":"2026-10-31","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-10-31T19:00:00Z","calcolo_versione":2,
    "pausa_inizio":"23:45:00","pausa_fine":"00:15:00","pausa_minuti":30,
    "pausa_inizio_at":"2026-10-31T22:45:00Z","pausa_fine_at":"2026-10-31T23:15:00Z"])
precondition(EmployeeShiftState(resumed) == .working)
precondition(resumed.elapsedHours(at: formatter.date(from:"2026-11-01T01:00:00Z")!) == 5.5)
let dstBreak = try entry(["id":"pause","data":"2026-10-24","ora_ingresso":"20:00:00",
    "ingresso_at":"2026-10-24T18:00:00Z","calcolo_versione":2,
    "pausa_inizio_at":"2026-10-25T00:30:00Z","pausa_fine_at":"2026-10-25T01:30:00Z"])
precondition(dstBreak.elapsedHours(at: formatter.date(from:"2026-10-25T03:00:00Z")!) == 8)
let closed = try entry(["id":"night","data":"2026-10-31","ora_ingresso":"20:00:00",
    "ora_uscita":"02:00:00","ore_lavorate":6,"giorno":"2026-11-01","ore_giornaliere":2,
    "data_uscita":"2026-11-01"])
precondition(closed.reportDay == "2026-11-01")
precondition(closed.reportHours == 2)
precondition(closed.elapsedHours(at: Date()) == 6)
precondition(EmployeeShiftState(closed).actionTitle == "Timbra ingresso")
let firstDay = try entry(["id":"night","data":"2026-10-31","giorno":"2026-10-31","ore_giornaliere":4])
precondition(firstDay.reportID != closed.reportID)
let historical = try entry(["id":"old","data":"2026-09-01","ora_ingresso":"08:00:00",
    "ora_uscita":"17:00:00","ore_lavorate":8])
precondition(historical.reportHours == 8)
precondition(historical.checkIn == "08:00:00")
let legacyOpen = try entry(["id":"legacy","data":"2026-11-01","ora_ingresso":"08:00"])
precondition(legacyOpen.elapsedHours(at: formatter.date(from:"2026-11-01T09:00:00Z")!) == 2)
let legacyPause = try entry(["id":"legacy","data":"2026-11-01","ora_ingresso":"08:00","pausa_inizio":"09:00"])
precondition(legacyPause.elapsedHours(at: formatter.date(from:"2026-11-01T09:00:00Z")!) == 1)
let empty = try entry(["id":"empty","data":"2026-11-01","ora_ingresso":"08:00:00",
    "ora_uscita":"","ingresso_at":"2026-11-01T07:00:00Z",
    "pausa_inizio":"","pausa_fine":"","calcolo_versione":2])
precondition(empty.elapsedHours(at: formatter.date(from:"2026-11-01T09:00:00Z")!) == 2)
precondition(EmployeeShiftState(empty) == .working)
let second = try entry(["id":"second","data":"2026-11-01","ora_ingresso":"10:00:00"])
let tied = try entry(["id":"another","data":"2026-11-01","ora_ingresso":"10:00:00"])
let noEntry = try entry(["id":"no-entry","data":"2026-11-02"])
let ordered = EmployeeAttendance.orderedOpen([night, second, empty, closed, noEntry, tied])
precondition(ordered.map(\\.id) == ["another", "second", "empty", "night"])
precondition(selectedEmployeeAttendance(ordered, selectedID:nil)?.id == "another")
precondition(selectedEmployeeAttendance(ordered, selectedID:"night")?.id == "night")
precondition(selectedEmployeeAttendance(ordered, selectedID:"gone")?.id == "another")
precondition(selectedEmployeeAttendance([], selectedID:"night") == nil)
print("PASS: iOS midnight, DST, daily accounting, re-entry and historical decoding")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS calendar absences match shared reasons, inclusive dates, targeting and longest expiry', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeCalendarAbsence:'), service.indexOf('struct EmployeeClockReminder:'));
    const source = `
import Foundation
${model}
func absence(_ reason: String?, users: [String]? = ["employee"], start: String = "2026-11-01", end: String = "2026-11-05") throws -> EmployeeCalendarAbsence {
    var values: [String: Any] = ["id":UUID().uuidString,"data_inizio":start,"data_fine":end]
    if let reason { values["motivo"] = reason }
    if let users { values["user_ids"] = users }
    return try JSONDecoder().decode(EmployeeCalendarAbsence.self, from: JSONSerialization.data(withJSONObject: values))
}
for (reason, label) in [
    ("Mutua - certificato", "Mutua"), ("MALATTIA", "Mutua"), ("Permessi personali", "Permesso"),
    ("Permesso", "Permesso"), ("Ferie estive", "Ferie"), ("Aspettativa", "Aspettativa"),
    ("Maternità", "Maternità"), ("MATERNITA", "Maternità")
] {
    let value = try absence(reason)
    precondition(value.type == label)
}
for reason in ["Chiusura", "impermeabilizzazione", "mutualmente", "feriemazione"] {
    let value = try absence(reason)
    precondition(value.type == nil)
}
let noReason = try absence(nil)
precondition(noReason.type == nil)
let mutua = try absence("Mutua")
for day in ["2026-11-01", "2026-11-03", "2026-11-05"] {
    precondition(mutua.applies(to:"employee", day:day))
}
for day in ["2026-10-31", "2026-11-06"] {
    precondition(!mutua.applies(to:"employee", day:day))
}
precondition(!mutua.applies(to:"another", day:"2026-11-03"))
let all = try absence("Ferie", users:nil)
let everyone = try absence("Ferie", users:[])
precondition(all.applies(to:"another", day:"2026-11-03"))
precondition(everyone.applies(to:"another", day:"2026-11-03"))
let longest = try absence("Mutua", end:"2026-11-30")
let blocked = try absence("Chiusura aziendale", end:"2026-12-01")
precondition(EmployeeCalendarAbsence.current(in:[mutua,longest,blocked], employeeID:"employee", day:"2026-11-03")?.id == longest.id)
precondition(EmployeeCalendarAbsence.current(in:[mutua], employeeID:"employee", day:"2026-11-06") == nil)
print("PASS: iOS absence labels, inclusive range, employee targeting and expiry")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS reminders never apply to another shift or stale attendance phase', () => {
    const root = new URL('../ASTIOS/ZGDipendenti/Sources/', import.meta.url);
    const service = readFileSync(new URL('EmployeeSupabaseService.swift', root), 'utf8');
    const breakdown = readFileSync(new URL('../ASTIOS/ASTPanel/Models/AttendanceBreakdown.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeAttendance:'), service.indexOf('struct EmployeeTask:'));
    const source = `
import Foundation
${breakdown}
${model}
func entry(_ values: [String: Any]) throws -> EmployeeAttendance {
    try JSONDecoder().decode(EmployeeAttendance.self, from: JSONSerialization.data(withJSONObject: values))
}
let day = "2026-11-01"
let working = try entry(["id":"work","data":day,"ora_ingresso":"08:00"])
let paused = try entry(["id":"work","data":day,"ora_ingresso":"08:00","pausa_inizio":"12:00"])
let resumed = try entry(["id":"work","data":day,"ora_ingresso":"08:00","pausa_inizio":"12:00","pausa_fine":"12:30"])
let closed = try entry(["id":"work","data":day,"ora_ingresso":"08:00","ora_uscita":"17:00"])
let old = try entry(["id":"old","data":"2026-10-31","ora_ingresso":"20:00"])
precondition(EmployeeClockReminder(stage:"entry",day:day).matches(nil))
precondition(!EmployeeClockReminder(stage:"entry",day:day).matches(working))
precondition(EmployeeClockReminder(stage:"break_start",day:day).matches(working))
precondition(!EmployeeClockReminder(stage:"break_start",day:day).matches(paused))
precondition(EmployeeClockReminder(stage:"break_end",day:day).matches(paused))
precondition(!EmployeeClockReminder(stage:"break_end",day:day).matches(resumed))
precondition(EmployeeClockReminder(stage:"end_day",day:day).matches(resumed))
precondition(!EmployeeClockReminder(stage:"end_day",day:day).matches(paused))
for stage in ["break_start","break_end","end_day"] {
    precondition(!EmployeeClockReminder(stage:stage,day:day).matches(closed))
    precondition(!EmployeeClockReminder(stage:stage,day:day).matches(old))
}
precondition(!EmployeeClockReminder(stage:"unknown",day:day).matches(working))
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS admin attendance labels and CSV use minute precision without changing raw values', () => {
    const root = new URL('../ASTIOS/ASTPanel/', import.meta.url);
    const models = readFileSync(new URL('Models/AdminModels.swift', root), 'utf8');
    const breakdown = readFileSync(new URL('Models/AttendanceBreakdown.swift', root), 'utf8');
    const model = models.slice(models.indexOf('struct AdminTimeEntry:'), models.indexOf('struct CommunicationUpload:'));
    const source = `
import Foundation
struct RequestUserSummary: Decodable, Sendable {}
${breakdown}
${model}
let id = UUID().uuidString
let values: [String: Any] = [
    "id": id, "userId": id, "data": "2026-10-31", "tipo": "normale",
    "oraIngresso": "20:15:23.123456", "oraUscita": "02:00:59.999999",
    "dataUscita": "2026-11-01"
]
let entry = try JSONDecoder().decode(AdminTimeEntry.self, from: JSONSerialization.data(withJSONObject: values))
precondition(entry.entryLabel == "20:15")
precondition(entry.exitLabel == "02:00 (2026-11-01)")
precondition(entry.oraIngresso == "20:15:23.123456")
precondition(AdminTimeEntry.clockLabel(nil) == "—")
precondition(AdminTimeEntry.clockLabel("12:30:45.123") == "12:30")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
    const view = readFileSync(new URL('Views/TimeManagementView.swift', root), 'utf8');
    assert.ok(view.includes('csv(entry.oraIngresso == nil ? "" : entry.entryLabel)'));
    assert.ok(view.includes('csv(entry.exitLabel)'));
});
