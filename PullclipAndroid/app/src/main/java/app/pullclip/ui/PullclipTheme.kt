package app.pullclip.ui

import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Tag
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import app.pullclip.core.UrlClassifier
import app.pullclip.model.SiteKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

object PullclipPalette {
    val AccentLight = Color(0xFF5B5BF7)
    val AccentLightSoft = Color(0xFF7B7BFF)
    val AccentDark = Color(0xFF8A8AFF)
    val AccentDarkContainer = Color(0xFF23244A)
    val AccentLightContainer = Color(0xFFEDEEFF)

    val SuccessLight = Color(0xFF1F8F5F)
    val SuccessDark = Color(0xFF4ADE80)
    val WarningLight = Color(0xFFC26A0A)
    val WarningDark = Color(0xFFFBBF24)

    fun siteColor(site: SiteKind, darkTheme: Boolean): Color = when (site) {
        SiteKind.YOUTUBE -> if (darkTheme) Color(0xFFFF6B6B) else Color(0xFFD92D20)
        SiteKind.X -> if (darkTheme) Color(0xFFE5E7EB) else Color(0xFF1F2329)
        SiteKind.BILIBILI -> if (darkTheme) Color(0xFF4DC4F7) else Color(0xFF0095D9)
        SiteKind.TELEGRAM -> if (darkTheme) Color(0xFF52B8F2) else Color(0xFF229ED9)
        SiteKind.OTHER -> if (darkTheme) AccentDark else AccentLight
    }

    fun siteIcon(site: SiteKind): ImageVector = when (site) {
        SiteKind.YOUTUBE -> Icons.Rounded.PlayArrow
        SiteKind.X -> Icons.Rounded.Tag
        SiteKind.BILIBILI -> Icons.Rounded.Tv
        SiteKind.TELEGRAM -> Icons.AutoMirrored.Rounded.Send
        SiteKind.OTHER -> Icons.Rounded.Language
    }
}

private val PullclipLightColorScheme = lightColorScheme(
    primary = PullclipPalette.AccentLight,
    onPrimary = Color.White,
    primaryContainer = PullclipPalette.AccentLightContainer,
    onPrimaryContainer = Color(0xFF26268F),
    secondary = Color(0xFF565B73),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE9ECF5),
    onSecondaryContainer = Color(0xFF1E2233),
    background = Color(0xFFF5F6FA),
    onBackground = Color(0xFF12141C),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF12141C),
    surfaceVariant = Color(0xFFECEFF6),
    onSurfaceVariant = Color(0xFF5B6172),
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFF8F9FC),
    surfaceContainer = Color(0xFFF1F3F9),
    surfaceContainerHigh = Color(0xFFEAEDF5),
    surfaceContainerHighest = Color(0xFFE2E6F0),
    outline = Color(0xFFD2D7E5),
    outlineVariant = Color(0xFFE4E7F0),
    error = Color(0xFFD92D20),
    onError = Color.White,
    errorContainer = Color(0xFFFEE4E2),
    onErrorContainer = Color(0xFF7A271A),
)

private val PullclipDarkColorScheme = darkColorScheme(
    primary = PullclipPalette.AccentDark,
    onPrimary = Color(0xFF0E0F24),
    primaryContainer = PullclipPalette.AccentDarkContainer,
    onPrimaryContainer = Color(0xFFDCDDFE),
    secondary = Color(0xFFB7BDD2),
    onSecondary = Color(0xFF222638),
    secondaryContainer = Color(0xFF242736),
    onSecondaryContainer = Color(0xFFDCE0EE),
    background = Color(0xFF0E0F14),
    onBackground = Color(0xFFF2F3F8),
    surface = Color(0xFF171821),
    onSurface = Color(0xFFF2F3F8),
    surfaceVariant = Color(0xFF222431),
    onSurfaceVariant = Color(0xFF9EA4B8),
    surfaceContainerLowest = Color(0xFF0B0C10),
    surfaceContainerLow = Color(0xFF14151D),
    surfaceContainer = Color(0xFF1A1C26),
    surfaceContainerHigh = Color(0xFF222533),
    surfaceContainerHighest = Color(0xFF2B2E3E),
    outline = Color(0xFF393E52),
    outlineVariant = Color(0xFF272A38),
    error = Color(0xFFF97066),
    onError = Color(0xFF3B0906),
    errorContainer = Color(0xFF451614),
    onErrorContainer = Color(0xFFFECDCA),
)

@Composable
fun PullclipTheme(
    darkTheme: Boolean,
    content: @Composable () -> Unit,
) {
    MaterialTheme(
        colorScheme = if (darkTheme) PullclipDarkColorScheme else PullclipLightColorScheme,
        content = content,
    )
}

fun Modifier.tactilePressScale(interactionSource: InteractionSource): Modifier = composed {
    val pressed by interactionSource.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.97f else 1f,
        animationSpec = tween(durationMillis = 120, easing = FastOutSlowInEasing),
        label = "tactilePressScale",
    )
    this.graphicsLayer {
        scaleX = scale
        scaleY = scale
    }
}

private object ThumbnailCache {
    private val cache = LruCache<String, ImageBitmap>(32)

    fun get(url: String): ImageBitmap? = synchronized(cache) { cache.get(url) }
    fun put(url: String, bitmap: ImageBitmap) = synchronized(cache) { cache.put(url, bitmap) }
}

@Composable
fun NetworkThumbnail(
    url: String?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    fallbackIcon: ImageVector = Icons.Rounded.Movie,
) {
    val cached = if (!url.isNullOrBlank()) ThumbnailCache.get(url) else null
    val bitmap by produceState<ImageBitmap?>(initialValue = cached, key1 = url) {
        if (url.isNullOrBlank()) {
            value = null
            return@produceState
        }
        ThumbnailCache.get(url)?.let {
            value = it
            return@produceState
        }
        value = withContext(Dispatchers.IO) {
            loadImageBitmap(url)?.also { ThumbnailCache.put(url, it) }
        }
    }

    val imageAlpha by animateFloatAsState(
        targetValue = if (bitmap != null) 1f else 0f,
        animationSpec = tween(durationMillis = 220, easing = FastOutSlowInEasing),
        label = "thumbnailFadeIn",
    )

    Box(
        modifier = modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = fallbackIcon,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
            modifier = Modifier.size(22.dp),
        )
        val loaded = bitmap
        if (loaded != null) {
            Image(
                bitmap = loaded,
                contentDescription = contentDescription,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = imageAlpha },
            )
        }
    }
}

private fun loadImageBitmap(urlStr: String): ImageBitmap? {
    var conn: HttpURLConnection? = null
    return try {
        conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 8_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", UrlClassifier.HTTP_USER_AGENT)
        }
        if (conn.responseCode !in 200..299) return null
        conn.inputStream.use { stream ->
            BitmapFactory.decodeStream(stream)?.asImageBitmap()
        }
    } catch (_: Exception) {
        null
    } finally {
        conn?.disconnect()
    }
}

@Composable
fun ShimmerBox(modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "shimmer")
    val alpha by transition.animateFloat(
        initialValue = 0.35f,
        targetValue = 0.72f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 850, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "shimmerAlpha",
    )
    Box(
        modifier = modifier.background(
            MaterialTheme.colorScheme.surfaceContainerHighest.copy(alpha = alpha),
        ),
    )
}
