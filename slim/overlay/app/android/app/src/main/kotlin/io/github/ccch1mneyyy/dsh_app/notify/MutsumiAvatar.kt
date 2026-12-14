package io.github.ccch1mneyyy.dsh_app.notify

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import io.github.ccch1mneyyy.dsh_app.R

internal object MutsumiAvatar {
    private val avatars = mutableMapOf<Pair<Int, Int>, Bitmap>()

    fun forLive(ctx: Context, mood: String, kind: LiveContent.Kind): Bitmap = avatar(ctx, when (kind) {
        LiveContent.Kind.WAITING -> R.drawable.mutsumi_avatar_waiting
        LiveContent.Kind.RUNNING -> when (mood) {
            "working", "juggling", "sweeping" -> R.drawable.mutsumi_avatar_working
            else -> R.drawable.mutsumi_avatar_idle
        }
        LiveContent.Kind.DONE -> R.drawable.mutsumi_avatar_happy
        LiveContent.Kind.FAILED -> R.drawable.mutsumi_avatar_sleepy
        LiveContent.Kind.PHONE -> R.drawable.mutsumi_avatar_idle
    })

    fun forAlert(ctx: Context, mood: String?, kind: String): Bitmap = avatar(ctx, when (mood) {
        "working" -> R.drawable.mutsumi_avatar_working
        "waiting" -> R.drawable.mutsumi_avatar_waiting
        "sleepy" -> R.drawable.mutsumi_avatar_sleepy
        "happy" -> R.drawable.mutsumi_avatar_happy
        "idle" -> R.drawable.mutsumi_avatar_idle
        null -> when (kind) {
            "attention" -> R.drawable.mutsumi_avatar_waiting
            "done" -> R.drawable.mutsumi_avatar_happy
            "failed" -> R.drawable.mutsumi_avatar_sleepy
            else -> R.drawable.mutsumi_avatar_idle
        }
        else -> R.drawable.mutsumi_avatar_idle
    })

    @Synchronized
    private fun avatar(ctx: Context, res: Int): Bitmap {
        val size = (64 * ctx.resources.displayMetrics.density).toInt().coerceIn(96, 256)
        return avatars.getOrPut(res to size) {
            val source = requireNotNull(BitmapFactory.decodeResource(ctx.resources, res)) {
                "Invalid Mutsumi avatar resource: ${ctx.resources.getResourceEntryName(res)}"
            }
            val scale = size.toFloat() / minOf(source.width, source.height)
            val matrix = Matrix().apply {
                setScale(scale, scale)
                postTranslate((size - source.width * scale) / 2f, (size - source.height * scale) / 2f)
            }
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                    setLocalMatrix(matrix)
                }
            }
            val result = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val radius = size / 2f
            Canvas(result).drawCircle(radius, radius, radius, paint)
            result
        }
    }
}
