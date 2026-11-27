package it.zgimpianti.amministratori

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.activity.compose.BackHandler
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.sin

internal class AppIntroLaunchState {
    private val claimed = AtomicBoolean(false)

    fun claim(restoredActivity: Boolean): Boolean = !claimed.getAndSet(true) && !restoredActivity
}

internal val appIntroLaunchState = AppIntroLaunchState()

@Composable
internal fun AppIntro(
    showOnLaunch: Boolean,
    edition: AppIntroEdition = AppIntroEdition.OFFICIAL,
    content: @Composable () -> Unit
) {
    var showing by rememberSaveable { mutableStateOf(showOnLaunch) }
    val progress = remember { Animatable(0f) }
    LaunchedEffect(showing, showOnLaunch) {
        if (!showOnLaunch) showing = false
        else if (showing) {
            progress.animateTo(1f, tween(3500, easing = LinearEasing))
            showing = false
        }
    }
    Box(Modifier.fillMaxSize()) {
        Box(if (showing) Modifier.fillMaxSize().graphicsLayer {
            alpha = ((progress.value - .85f) / .15f).coerceIn(0f, 1f)
        }.clearAndSetSemantics {} else Modifier.fillMaxSize()) {
            content()
        }
        if (showing) {
            BackHandler { showing = false }
            val value = progress.value
            val backgroundColor = when (edition) {
                AppIntroEdition.AUTUMN -> AdminColors.PrimarySoft
                AppIntroEdition.HALLOWEEN -> HalloweenCream
                AppIntroEdition.OFFICIAL -> Color.White
            }
            val introAccent = if (edition == AppIntroEdition.HALLOWEEN) HalloweenCopper else AdminColors.Primary
            Box(
                Modifier.fillMaxSize().background(backgroundColor)
                    .clickable(onClickLabel = "Continua nell'app") { showing = false }
                    .graphicsLayer { alpha = ((1f - value) / .15f).coerceIn(0f, 1f) },
                contentAlignment = Alignment.Center
            ) {
                when (edition) {
                    AppIntroEdition.AUTUMN -> AutumnBackdrop(value)
                    AppIntroEdition.HALLOWEEN -> HalloweenBackdrop(value)
                    AppIntroEdition.OFFICIAL -> IntroEnergyBackdrop(value)
                }
                Column(
                    Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = 32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    if (edition != AppIntroEdition.OFFICIAL) {
                        Text(
                            if (edition == AppIntroEdition.AUTUMN) "AUTUNNO" else "HALLOWEEN",
                            style = MaterialTheme.typography.titleLarge.copy(
                                fontFamily = FontFamily.Serif,
                                fontWeight = FontWeight.Bold,
                                fontStyle = FontStyle.Italic,
                                letterSpacing = 2.sp,
                                shadow = if (edition == AppIntroEdition.HALLOWEEN) Shadow(Color(0xFF5C2D19).copy(alpha = .28f), Offset(0f, 2f)) else null
                            ),
                            color = if (edition == AppIntroEdition.AUTUMN) introAccent else HalloweenOrange,
                            modifier = Modifier.padding(bottom = 12.dp).graphicsLayer {
                                alpha = ((value - .05f) / .22f).coerceIn(0f, 1f)
                                scaleX = .94f + .06f * alpha
                                scaleY = .94f + .06f * alpha
                            }
                        )
                    }
                    Text(
                        "ZG AMMINISTRATORI",
                        style = MaterialTheme.typography.labelMedium,
                        fontSize = 12.sp,
                        letterSpacing = 3.sp, fontWeight = FontWeight.SemiBold,
                        color = introAccent,
                        modifier = Modifier.padding(bottom = 24.dp).graphicsLayer {
                            alpha = ((value - .18f) / .2f).coerceIn(0f, 1f)
                            translationY = (1f - (value / .5f).coerceIn(0f, 1f)) * 8.dp.toPx()
                        }
                    )
                    Image(
                        painterResource(
                            if (edition != AppIntroEdition.OFFICIAL) R.drawable.zg_official_logo_transparent
                            else R.drawable.zg_official_logo
                        ), "ZG Impianti S.R.L.",
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.sizeIn(maxWidth = 360.dp).fillMaxWidth().height(160.dp).graphicsLayer {
                            val reveal = FastOutSlowInEasing.transform(((value - .08f) / .48f).coerceIn(0f, 1f))
                            alpha = reveal
                            val scale = .88f + .12f * reveal
                            scaleX = scale; scaleY = scale
                            translationY = (1f - reveal) * 14.dp.toPx()
                        }
                    )
                    Spacer(Modifier.height(24.dp))
                    Canvas(Modifier.sizeIn(maxWidth = 120.dp).fillMaxWidth().height(12.dp)) {
                        val reveal = FastOutSlowInEasing.transform((value / .75f).coerceIn(0f, 1f))
                        val middle = size.height / 2
                        val half = size.width / 2 * reveal
                        drawLine(
                            Brush.horizontalGradient(listOf(Color.Transparent, introAccent, Color.Transparent)),
                            Offset(size.width / 2 - half, middle), Offset(size.width / 2 + half, middle),
                            strokeWidth = 2.dp.toPx(), cap = StrokeCap.Round
                        )
                        drawCircle(introAccent, 3.dp.toPx(), Offset(size.width / 2, middle), alpha = reveal)
                    }
                }
                Text(
                    "Tocca per continuare",
                    modifier = Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing)
                        .padding(24.dp).background(backgroundColor.copy(alpha = .95f), RoundedCornerShape(50))
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    style = MaterialTheme.typography.bodySmall,
                    color = if (edition == AppIntroEdition.AUTUMN) AdminColors.Primary else AdminColors.Muted
                )
            }
        }
    }
}

internal enum class AppIntroEdition { OFFICIAL, HALLOWEEN, AUTUMN }

@Composable
private fun AutumnBackdrop(progress: Float) {
    val reveal = FastOutSlowInEasing.transform((progress / .65f).coerceIn(0f, 1f))
    Image(
        painterResource(R.drawable.autumn_intro), contentDescription = null,
        contentScale = ContentScale.Crop,
        modifier = Modifier.fillMaxSize().graphicsLayer {
            alpha = reveal
            scaleX = 1.02f - .02f * reveal
            scaleY = 1.02f - .02f * reveal
        }
    )
}

private val HalloweenCream = Color(0xFFFAF6EF)
private val HalloweenCopper = Color(0xFFBC572B)
private val HalloweenOrange = Color(0xFFEE741D)
private val OfficialIntroGreen = Color(0xFF006B5E)

@Composable
private fun HalloweenBackdrop(progress: Float) {
    Canvas(Modifier.fillMaxSize()) {
        drawRect(HalloweenCream)
        val center = Offset(size.width / 2, size.height / 2)
        val enter = FastOutSlowInEasing.transform((progress / .65f).coerceIn(0f, 1f))
        val paths = listOf(
            listOf(Offset(0f, .18f), Offset(.12f, .18f), Offset(.23f, .27f), Offset(.23f, .35f)),
            listOf(Offset(1f, .22f), Offset(.89f, .22f), Offset(.78f, .31f), Offset(.78f, .38f)),
            listOf(Offset(0f, .77f), Offset(.15f, .77f), Offset(.29f, .68f), Offset(.29f, .62f)),
            listOf(Offset(1f, .82f), Offset(.86f, .82f), Offset(.72f, .73f), Offset(.72f, .66f))
        )
        paths.forEachIndexed { index, points ->
            val path = Path().apply {
                points.forEachIndexed { pointIndex, point ->
                    val x = point.x * size.width
                    val y = point.y * size.height
                    if (pointIndex == 0) moveTo(x, y) else lineTo(x, y)
                }
            }
            val phase = ((progress - index * .035f) / .65f).coerceIn(0f, 1f)
            val measure = PathMeasure().apply { setPath(path, false) }
            val segment = Path()
            measure.getSegment(0f, measure.length * phase, segment)
            drawPath(path, HalloweenCopper, alpha = .09f, style = Stroke(1.dp.toPx(), cap = StrokeCap.Round))
            drawPath(segment, HalloweenCopper, alpha = .36f, style = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round))
            if (phase > 0f) {
                val tip = measure.getPosition(measure.length * phase)
                drawCircle(HalloweenCopper, 3.dp.toPx(), tip, alpha = .75f)
            }
        }
        val ring = size.minDimension * (.38f + .12f * enter)
        drawCircle(HalloweenCopper, ring, center, alpha = .08f * (1f - progress), style = Stroke(1.dp.toPx()))
        drawHalloweenPumpkin(Offset(size.width * .105f, size.height * .30f), size.minDimension * .068f, enter)
        drawHalloweenPumpkin(Offset(size.width * .895f, size.height * .72f), size.minDimension * .074f, enter)
        drawHalloweenSkeleton(Offset(size.width * .045f, size.height * .68f), size.minDimension * .030f, enter, true)
        drawHalloweenSkeleton(Offset(size.width * .955f, size.height * .31f), size.minDimension * .030f, enter, false)

        listOf(0f to .16f, .58f to .82f).forEachIndexed { index, (offset, height) ->
            val travel = (progress * 1.12f + offset).rem(1.18f) / 1.18f
            val batScale = size.minDimension * (if (index == 0) .045f else .038f)
            val x = -batScale * 2f + travel * (size.width + batScale * 4f)
            val bob = sin((progress * 2.0 + index * .7f) * (PI * 2.0)).toFloat() * size.height * .015f
            drawHalloweenBat(Offset(x, size.height * height + bob), batScale, progress, index == 1)
        }
    }
}

private fun DrawScope.drawHalloweenPumpkin(center: Offset, radius: Float, reveal: Float) {
    val alpha = (.58f * reveal).coerceIn(0f, .58f)
    val bodySize = androidx.compose.ui.geometry.Size(radius * 2f, radius * 1.5f)
    val top = center.y - bodySize.height / 2
    val left = center.x - bodySize.width / 2
    drawOval(HalloweenOrange.copy(alpha = alpha), Offset(left, top), bodySize)
    drawOval(Color(0xFFFF9A32).copy(alpha = alpha * .9f), Offset(left + radius * .18f, top + radius * .03f), bodySize.copy(width = radius * 1.02f))
    drawOval(Color(0xFFE95F16).copy(alpha = alpha * .84f), Offset(left + radius * .67f, top + radius * .03f), bodySize.copy(width = radius * .64f))
    drawLine(Color(0xFFB94E16).copy(alpha = alpha * .75f), Offset(center.x - radius * .18f, top + radius * .12f), Offset(center.x - radius * .18f, top + radius * 1.34f), radius * .035f)
    drawLine(Color(0xFFB94E16).copy(alpha = alpha * .75f), Offset(center.x + radius * .18f, top + radius * .12f), Offset(center.x + radius * .18f, top + radius * 1.34f), radius * .035f)
    val stem = Path().apply {
        moveTo(center.x, top + radius * .08f)
        lineTo(center.x + radius * .12f, top - radius * .30f)
        lineTo(center.x + radius * .34f, top - radius * .35f)
        lineTo(center.x + radius * .26f, top + radius * .10f)
        close()
    }
    drawPath(stem, Color(0xFF466443).copy(alpha = alpha))
    val faceColor = Color(0xFF482719).copy(alpha = alpha)
    val eyeRadius = radius * .13f
    drawCircle(faceColor, eyeRadius, Offset(center.x - radius * .36f, center.y - radius * .08f))
    drawCircle(faceColor, eyeRadius, Offset(center.x + radius * .36f, center.y - radius * .08f))
    val smile = Path().apply {
        moveTo(center.x - radius * .40f, center.y + radius * .24f)
        quadraticTo(center.x, center.y + radius * .68f, center.x + radius * .40f, center.y + radius * .24f)
    }
    drawPath(smile, faceColor, style = Stroke(width = radius * .11f, cap = StrokeCap.Round))
}

private fun DrawScope.drawHalloweenBat(center: Offset, scale: Float, progress: Float, alternate: Boolean) {
    val body = Color(0xFF332A32).copy(alpha = .9f)
    val phase = progress * 4.8f + if (alternate) .45f else 0f
    val wing = sin(phase * (PI * 2.0)).toFloat() * scale * .20f
    val left = Path().apply {
        moveTo(center.x - scale * .10f, center.y)
        cubicTo(center.x - scale * .42f, center.y - scale * .42f - wing, center.x - scale * .82f, center.y - scale * .42f, center.x - scale, center.y - scale * .08f)
        lineTo(center.x - scale * .62f, center.y - scale * .02f)
        lineTo(center.x - scale * .55f, center.y + scale * .25f)
        lineTo(center.x - scale * .25f, center.y + scale * .14f)
        lineTo(center.x, center.y + scale * .30f)
        close()
    }
    val right = Path().apply {
        moveTo(center.x + scale * .10f, center.y)
        cubicTo(center.x + scale * .42f, center.y - scale * .42f - wing, center.x + scale * .82f, center.y - scale * .42f, center.x + scale, center.y - scale * .08f)
        lineTo(center.x + scale * .62f, center.y - scale * .02f)
        lineTo(center.x + scale * .55f, center.y + scale * .25f)
        lineTo(center.x + scale * .25f, center.y + scale * .14f)
        lineTo(center.x, center.y + scale * .30f)
        close()
    }
    drawPath(left, body)
    drawPath(right, body)
    drawOval(body, Offset(center.x - scale * .13f, center.y - scale * .17f), androidx.compose.ui.geometry.Size(scale * .26f, scale * .50f))
    val ears = Path().apply {
        moveTo(center.x - scale * .12f, center.y - scale * .06f)
        lineTo(center.x - scale * .18f, center.y - scale * .38f)
        lineTo(center.x, center.y - scale * .19f)
        lineTo(center.x + scale * .18f, center.y - scale * .38f)
        lineTo(center.x + scale * .12f, center.y - scale * .06f)
        close()
    }
    drawPath(ears, body)
}

private fun DrawScope.drawHalloweenSkeleton(center: Offset, scale: Float, reveal: Float, raised: Boolean) {
    val bone = Color(0xFFEEE4D5).copy(alpha = .84f * reveal)
    val outline = Color(0xFF59473B).copy(alpha = .78f * reveal)
    val stroke = scale * .12f
    val skull = Offset(center.x, center.y - scale * 1.12f)
    drawOval(bone, Offset(skull.x - scale * .38f, skull.y - scale * .34f), androidx.compose.ui.geometry.Size(scale * .76f, scale * .68f))
    drawCircle(outline, scale * .09f, Offset(skull.x - scale * .14f, skull.y - scale * .01f))
    drawCircle(outline, scale * .09f, Offset(skull.x + scale * .14f, skull.y - scale * .01f))
    drawLine(outline, Offset(skull.x, skull.y + scale * .06f), Offset(skull.x - scale * .03f, skull.y + scale * .14f), stroke * .5f)

    val spineTop = Offset(center.x, center.y - scale * .34f)
    val spineBottom = Offset(center.x, center.y + scale * .66f)
    drawLine(bone, Offset(center.x, skull.y + scale * .34f), spineBottom, stroke, cap = StrokeCap.Round)
    listOf(.02f, .24f, .46f).forEach { rib ->
        val y = center.y + scale * rib
        drawLine(bone, Offset(center.x - scale * .27f, y), Offset(center.x + scale * .27f, y), stroke * .72f, cap = StrokeCap.Round)
    }
    val leftElbow = Offset(center.x - scale * .48f, spineTop.y + if (raised) -scale * .45f else scale * .18f)
    val rightElbow = Offset(center.x + scale * .48f, spineTop.y + if (raised) scale * .14f else -scale * .34f)
    drawLine(bone, spineTop, leftElbow, stroke, cap = StrokeCap.Round)
    drawLine(bone, leftElbow, Offset(leftElbow.x - scale * .10f, leftElbow.y - scale * .27f), stroke * .8f, cap = StrokeCap.Round)
    drawLine(bone, spineTop, rightElbow, stroke, cap = StrokeCap.Round)
    drawLine(bone, rightElbow, Offset(rightElbow.x + scale * .10f, rightElbow.y - scale * .25f), stroke * .8f, cap = StrokeCap.Round)
    drawLine(bone, spineBottom, Offset(center.x - scale * .25f, center.y + scale * 1.08f), stroke, cap = StrokeCap.Round)
    drawLine(bone, Offset(center.x - scale * .25f, center.y + scale * 1.08f), Offset(center.x - scale * .38f, center.y + scale * 1.22f), stroke * .8f, cap = StrokeCap.Round)
    drawLine(bone, spineBottom, Offset(center.x + scale * .25f, center.y + scale * 1.08f), stroke, cap = StrokeCap.Round)
    drawLine(bone, Offset(center.x + scale * .25f, center.y + scale * 1.08f), Offset(center.x + scale * .38f, center.y + scale * 1.22f), stroke * .8f, cap = StrokeCap.Round)
}

@Composable
private fun IntroEnergyBackdrop(progress: Float) {
    Canvas(Modifier.fillMaxSize()) {
        val center = Offset(size.width / 2, size.height / 2)
        val enter = FastOutSlowInEasing.transform((progress / .65f).coerceIn(0f, 1f))
        val radius = size.minDimension * (.48f + .12f * enter)
        drawCircle(
            Brush.radialGradient(
                0f to Color.White, .72f to Color.White, .86f to Color(0xFFEAF8F0), 1f to Color.White,
                center = center, radius = radius
            ),
            radius, center, alpha = .7f * enter
        )
        val paths = listOf(
            listOf(Offset(0f, .20f), Offset(.13f, .20f), Offset(.25f, .28f), Offset(.25f, .34f)),
            listOf(Offset(1f, .28f), Offset(.88f, .28f), Offset(.76f, .36f), Offset(.76f, .40f)),
            listOf(Offset(0f, .73f), Offset(.18f, .73f), Offset(.31f, .65f), Offset(.31f, .61f)),
            listOf(Offset(1f, .81f), Offset(.84f, .81f), Offset(.69f, .72f), Offset(.69f, .66f))
        )
        paths.forEachIndexed { index, points ->
            val path = Path().apply {
                points.forEachIndexed { pointIndex, point ->
                    val x = point.x * size.width
                    val y = point.y * size.height
                    if (pointIndex == 0) moveTo(x, y) else lineTo(x, y)
                }
            }
            val phase = ((progress - index * .035f) / .65f).coerceIn(0f, 1f)
            val measure = PathMeasure().apply { setPath(path, false) }
            val segment = Path()
            measure.getSegment(0f, measure.length * phase, segment)
            drawPath(path, OfficialIntroGreen, alpha = .055f, style = Stroke(1.dp.toPx(), cap = StrokeCap.Round))
            drawPath(segment, OfficialIntroGreen, alpha = .18f, style = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round))
            if (phase > 0f) {
                val tip = measure.getPosition(measure.length * phase)
                drawCircle(OfficialIntroGreen, 9.dp.toPx(), tip, alpha = .06f)
                drawCircle(OfficialIntroGreen, 3.dp.toPx(), tip, alpha = .65f)
            }
        }
        val ring = size.minDimension * (.34f + .23f * enter)
        drawCircle(
            OfficialIntroGreen, ring, center,
            alpha = .10f * (1f - progress), style = Stroke(1.dp.toPx())
        )
        drawCircle(
            OfficialIntroGreen, ring * 1.10f, center,
            alpha = .05f * (1f - progress), style = Stroke(1.dp.toPx())
        )
    }
}
