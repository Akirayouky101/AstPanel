package it.zgimpianti.dipendenti

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import it.zgimpianti.dipendenti.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest

internal data class AppRelease(
    val versionCode: Int,
    val versionName: String,
    val apkPath: String,
    val sha256: String
)

internal object AppUpdateRepository {
    private const val MAX_APK_BYTES = 157_286_400
    private const val BUCKET = "android-releases"

    suspend fun latestRelease(context: Context): AppRelease? = withContext(Dispatchers.IO) {
        val appId = URLEncoder.encode(BuildConfig.APPLICATION_ID, Charsets.UTF_8.name())
        val endpoint = "${BuildConfig.SUPABASE_URL}/rest/v1/android_app_releases" +
            "?application_id=eq.$appId&select=version_code,version_name,apk_path,sha256&limit=1"
        val connection = (URL(endpoint).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15_000
            readTimeout = 20_000
            setRequestProperty("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            setRequestProperty("Accept", "application/json")
        }
        try {
            val code = connection.responseCode
            if (code !in 200..299) throw IllegalStateException("Controllo aggiornamento non riuscito (HTTP $code).")
            val rows = JSONArray(connection.inputStream.bufferedReader().use { it.readText() })
            if (rows.length() == 0) throw IllegalStateException("Aggiornamenti non ancora configurati su Supabase.")
            val row = rows.getJSONObject(0)
            val release = AppRelease(
                versionCode = row.getInt("version_code"),
                versionName = row.getString("version_name"),
                apkPath = row.getString("apk_path"),
                sha256 = row.getString("sha256").lowercase()
            )
            require(release.versionCode > 0 && release.apkPath.startsWith("releases/") &&
                !release.apkPath.contains("..") && release.sha256.matches(Regex("[a-f0-9]{64}"))) {
                "Metadati aggiornamento non validi."
            }
            if (release.versionCode <= installedVersionCode(context)) null else release
        } finally {
            connection.disconnect()
        }
    }

    suspend fun download(context: Context, release: AppRelease, onProgress: (Int) -> Unit): File =
        withContext(Dispatchers.IO) {
            val directory = File(context.cacheDir, "updates").apply { mkdirs() }
            val apk = File(directory, "${release.versionCode}.apk")
            if (apk.isFile && apk.length() <= MAX_APK_BYTES && sha256(apk) == release.sha256) return@withContext apk
            val partial = File(directory, "${release.versionCode}.download")
            val encodedPath = release.apkPath.split('/').joinToString("/") { Uri.encode(it) }
            val endpoint = "${BuildConfig.SUPABASE_URL}/storage/v1/object/public/$BUCKET/$encodedPath"
            val connection = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15_000
                readTimeout = 30_000
                setRequestProperty("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            }
            try {
                val code = connection.responseCode
                if (code !in 200..299) throw IllegalStateException("Download aggiornamento non riuscito (HTTP $code).")
                val expectedSize = connection.contentLengthLong
                require(expectedSize in 1..MAX_APK_BYTES.toLong()) { "Dimensione APK non valida." }
                val digest = MessageDigest.getInstance("SHA-256")
                var received = 0L
                connection.inputStream.use { input ->
                    FileOutputStream(partial).use { output ->
                        val buffer = ByteArray(32 * 1024)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            received += count
                            require(received <= MAX_APK_BYTES) { "APK oltre la dimensione consentita." }
                            digest.update(buffer, 0, count)
                            output.write(buffer, 0, count)
                            onProgress((received * 100 / expectedSize).toInt().coerceIn(0, 100))
                        }
                    }
                }
                require(received == expectedSize && digest.digest().toHex() == release.sha256) {
                    "Verifica integrita APK non riuscita. Riprova il download."
                }
                if (apk.exists()) apk.delete()
                check(partial.renameTo(apk)) { "Impossibile preparare il file di aggiornamento." }
                apk
            } catch (failure: Throwable) {
                partial.delete()
                throw failure
            } finally {
                connection.disconnect()
            }
        }

    fun canInstallPackages(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || context.packageManager.canRequestPackageInstalls()

    fun installedVersionCode(context: Context): Int =
        PackageInfoCompat.getLongVersionCode(context.packageManager.getPackageInfo(context.packageName, 0)).toInt()

    fun requestInstallPermission(context: Context) {
        context.startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
            data = Uri.parse("package:${context.packageName}")
        })
    }

    fun install(context: Context, apk: File) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.verification-files", apk)
        context.startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        })
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(32 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().toHex()
    }

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }
}