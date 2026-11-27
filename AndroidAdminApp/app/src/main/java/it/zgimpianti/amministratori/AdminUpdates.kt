package it.zgimpianti.amministratori

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

internal data class AdminRelease(val code: Int, val name: String, val path: String, val sha256: String) {
    fun validate() {
        require(code > 0 && name.isNotBlank() &&
            path.startsWith("releases/${BuildConfig.APPLICATION_ID}/") &&
            path.split('/').all { it.isNotBlank() && it != "." && it != ".." } &&
            sha256.matches(Regex("[a-f0-9]{64}"))) { "Metadati aggiornamento amministratori non validi." }
    }
}

internal interface AdminUpdates {
    suspend fun latest(): AdminRelease?
    suspend fun download(release: AdminRelease, progress: (Int) -> Unit): File
}

internal class AndroidAdminUpdates(private val context: Context) : AdminUpdates {
    override suspend fun latest(): AdminRelease? = withContext(Dispatchers.IO) {
        val endpoint = "${BuildConfig.SUPABASE_URL}/rest/v1/android_app_releases" +
            "?application_id=eq.${BuildConfig.APPLICATION_ID}&select=version_code,version_name,apk_path,sha256&limit=1"
        val connection = connect(endpoint)
        try {
            check(connection.responseCode in 200..299) { "Impossibile verificare gli aggiornamenti (HTTP ${connection.responseCode})." }
            val rows = JSONArray(connection.inputStream.bufferedReader().use { it.readText() })
            check(rows.length() == 1) { "Canale aggiornamenti amministratori non ancora configurato. Contattare l'ufficio." }
            val row = rows.getJSONObject(0)
            val release = AdminRelease(row.getInt("version_code"), row.getString("version_name"), row.getString("apk_path"), row.getString("sha256").lowercase())
            release.validate()
            release.takeIf { it.code > installedCode() }
        } finally {
            connection.disconnect()
        }
    }

    override suspend fun download(release: AdminRelease, progress: (Int) -> Unit): File = withContext(Dispatchers.IO) {
        release.validate()
        val directory = File(context.cacheDir, "updates")
        check(directory.isDirectory || directory.mkdirs()) { "Impossibile preparare la cartella aggiornamenti." }
        val partial = File(directory, "${release.code}.download")
        val destination = File(directory, "${release.code}.apk")
        val path = release.path.split('/').joinToString("/") { Uri.encode(it) }
        val connection = connect("${BuildConfig.SUPABASE_URL}/storage/v1/object/public/android-releases/$path")
        try {
            check(connection.responseCode in 200..299) { "Download aggiornamento non riuscito (HTTP ${connection.responseCode})." }
            val size = connection.contentLengthLong
            require(size in 1..157_286_400L) { "Dimensione APK non valida." }
            val digest = MessageDigest.getInstance("SHA-256")
            var received = 0L
            connection.inputStream.use { input ->
                partial.outputStream().use { output ->
                    val buffer = ByteArray(32 * 1024)
                    while (true) {
                        currentCoroutineContext().ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        received += count
                        require(received <= size) { "APK oltre la dimensione prevista." }
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                        progress((received * 100 / size).toInt())
                    }
                }
            }
            check(received == size && digest.digest().toHex() == release.sha256) { "Verifica integrita APK non riuscita." }
            verifyPackage(partial, release)
            check(!destination.exists() || destination.delete()) { "Impossibile sostituire l'APK precedente." }
            check(partial.renameTo(destination)) { "Impossibile preparare l'APK." }
            destination
        } finally {
            connection.disconnect()
            check(!partial.exists() || partial.delete()) { "Impossibile rimuovere il download incompleto." }
        }
    }

    @Suppress("DEPRECATION")
    private fun verifyPackage(file: File, release: AdminRelease) {
        val manager = context.packageManager
        val candidate = manager.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNATURES)
            ?: error("Il file scaricato non e un APK valido.")
        val installed = manager.getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES)
        check(candidate.packageName == BuildConfig.APPLICATION_ID &&
            PackageInfoCompat.getLongVersionCode(candidate) == release.code.toLong() &&
            candidate.versionName == release.name) { "Pacchetto o versione APK non corrispondenti." }
        val candidateSignatures = candidate.signatures?.map { it.toByteArray().toList() }?.toSet().orEmpty()
        val installedSignatures = installed.signatures?.map { it.toByteArray().toList() }?.toSet().orEmpty()
        check(candidateSignatures.isNotEmpty() && candidateSignatures == installedSignatures) { "Firma APK diversa dall'app installata." }
    }

    @Suppress("DEPRECATION")
    private fun installedCode() = PackageInfoCompat.getLongVersionCode(context.packageManager.getPackageInfo(context.packageName, 0))

    private fun connect(url: String) = (URL(url).openConnection() as HttpURLConnection).apply {
        instanceFollowRedirects = false
        connectTimeout = 15_000
        readTimeout = 30_000
        setRequestProperty("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
    }
}

private fun ByteArray.toHex() = joinToString("") { "%02x".format(it) }

internal enum class UpdateStage { CHECKING, DOWNLOADING, INSTALL, READY, ERROR }
internal data class AdminUpdateState(
    val stage: UpdateStage = UpdateStage.CHECKING,
    val release: AdminRelease? = null,
    val apk: File? = null,
    val progress: Int = 0,
    val error: String? = null
)

internal class AdminUpdateViewModel(private val updates: AdminUpdates) : ViewModel() {
    private val mutable = MutableStateFlow(AdminUpdateState())
    val state = mutable.asStateFlow()
    init { check() }

    fun check() {
        if (state.value.stage == UpdateStage.READY) return
        mutable.value = AdminUpdateState()
        viewModelScope.launch {
            try {
                val release = updates.latest()
                if (release == null) {
                    mutable.value = AdminUpdateState(stage = UpdateStage.READY)
                } else {
                    mutable.value = AdminUpdateState(stage = UpdateStage.DOWNLOADING, release = release)
                    val file = updates.download(release) { progress -> mutable.update { it.copy(progress = progress) } }
                    mutable.update { it.copy(stage = UpdateStage.INSTALL, apk = file, progress = 100) }
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                mutable.update { it.copy(stage = UpdateStage.ERROR, error = error.message ?: "Aggiornamento non riuscito.") }
            }
        }
    }

    fun installerFailed(message: String) {
        mutable.update { it.copy(error = message) }
    }
}

internal fun installIntent(context: Context, apk: File): Intent =
    Intent(Intent.ACTION_VIEW).apply {
        setDataAndType(FileProvider.getUriForFile(context, "${context.packageName}.updates", apk), "application/vnd.android.package-archive")
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
