package com.sysutils.device_monitor

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import java.io.File

class SecureVideoActivity : Activity(), SurfaceHolder.Callback {

    private var mediaPlayer: MediaPlayer? = null
    private var dataSource: ChunkedEncryptedMediaDataSource? = null
    private lateinit var rootLayout: FrameLayout
    private lateinit var surfaceView: SurfaceView
    private lateinit var topBar: LinearLayout
    private lateinit var bottomBar: LinearLayout
    private lateinit var seekBar: SeekBar
    private lateinit var playPauseBtn: ImageButton
    private lateinit var timeText: TextView
    private lateinit var speedBtn: Button

    private val handler = Handler(Looper.getMainLooper())
    private var isUserSeeking = false
    private var controlsVisible = true
    private var videoWidth = 0
    private var videoHeight = 0
    private var speedIndex = 0
    private val speeds = floatArrayOf(1.0f, 1.5f, 2.0f, 0.75f)

    private val hideControlsRunnable = Runnable { setControlsVisible(false) }

    private val updateRunnable = object : Runnable {
        override fun run() {
            val mp = mediaPlayer
            if (mp != null && !isUserSeeking) {
                try {
                    val pos = mp.currentPosition
                    val dur = mp.duration
                    if (dur > 0) {
                        seekBar.max = dur
                        seekBar.progress = pos
                        timeText.text = "${formatMs(pos)} / ${formatMs(dur)}"
                    }
                } catch (_: Exception) {}
            }
            handler.postDelayed(this, 350)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        rootLayout = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            setOnClickListener {
                setControlsVisible(!controlsVisible)
            }
        }

        surfaceView = SurfaceView(this)
        surfaceView.holder.addCallback(this)
        rootLayout.addView(
            surfaceView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER
            )
        )

        // Top Bar
        topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.argb(150, 0, 0, 0))
            setPadding(32, 48, 24, 20)
        }
        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setBackgroundColor(Color.TRANSPARENT)
            setColorFilter(Color.WHITE)
            setOnClickListener { finish() }
        }
        speedBtn = Button(this).apply {
            text = "1.0x"
            setTextColor(Color.WHITE)
            textSize = 12f
            background = GradientDrawable().apply {
                setColor(Color.argb(120, 45, 212, 191))
                cornerRadius = 24f
            }
            setPadding(24, 8, 24, 8)
            setOnClickListener {
                cycleSpeed()
                scheduleAutoHide()
            }
        }
        topBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        topBar.addView(speedBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, 88).apply {
            marginEnd = 16
        })
        topBar.addView(closeBtn, LinearLayout.LayoutParams(100, 100))
        rootLayout.addView(
            topBar,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP
            )
        )

        // Bottom Controls Bar
        bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.argb(170, 0, 0, 0))
            setPadding(28, 16, 28, 40)
            isClickable = true
        }

        val seekRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        seekBar = SeekBar(this).apply {
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (fromUser) {
                        timeText.text = "${formatMs(progress)} / ${formatMs(sb?.max ?: 0)}"
                    }
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {
                    isUserSeeking = true
                    handler.removeCallbacks(hideControlsRunnable)
                }
                override fun onStopTrackingTouch(sb: SeekBar?) {
                    isUserSeeking = false
                    sb?.let { mediaPlayer?.seekTo(it.progress) }
                    scheduleAutoHide()
                }
            })
        }
        timeText = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 12f
            text = "00:00 / 00:00"
        }
        seekRow.addView(seekBar, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        seekRow.addView(timeText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        val buttonsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, 8, 0, 0)
        }
        val rewBtn = Button(this).apply {
            text = "-10s"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            setOnClickListener {
                seekBy(-10_000)
                scheduleAutoHide()
            }
        }
        playPauseBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_media_pause)
            setBackgroundColor(Color.TRANSPARENT)
            setColorFilter(Color.WHITE)
            setOnClickListener {
                val mp = mediaPlayer ?: return@setOnClickListener
                if (mp.isPlaying) {
                    mp.pause()
                    setImageResource(android.R.drawable.ic_media_play)
                    handler.removeCallbacks(hideControlsRunnable)
                } else {
                    mp.start()
                    setImageResource(android.R.drawable.ic_media_pause)
                    scheduleAutoHide()
                }
            }
        }
        val fwdBtn = Button(this).apply {
            text = "+10s"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            setOnClickListener {
                seekBy(10_000)
                scheduleAutoHide()
            }
        }

        buttonsRow.addView(rewBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, 100))
        buttonsRow.addView(playPauseBtn, LinearLayout.LayoutParams(140, 110))
        buttonsRow.addView(fwdBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, 100))

        bottomBar.addView(seekRow)
        bottomBar.addView(buttonsRow)

        rootLayout.addView(
            bottomBar,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
        )

        rootLayout.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            applyAspectRatio()
        }

        setContentView(rootLayout)
        scheduleAutoHide()
    }

    private fun seekBy(deltaMs: Int) {
        val mp = mediaPlayer ?: return
        val target = (mp.currentPosition + deltaMs).coerceIn(0, mp.duration.coerceAtLeast(0))
        mp.seekTo(target)
    }

    private fun cycleSpeed() {
        val mp = mediaPlayer ?: return
        speedIndex = (speedIndex + 1) % speeds.size
        val s = speeds[speedIndex]
        speedBtn.text = "${s}x"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                mp.playbackParams = mp.playbackParams.setSpeed(s)
            } catch (_: Exception) {}
        }
    }

    private fun setControlsVisible(visible: Boolean) {
        controlsVisible = visible
        val v = if (visible) View.VISIBLE else View.GONE
        topBar.visibility = v
        bottomBar.visibility = v
        if (visible) scheduleAutoHide() else handler.removeCallbacks(hideControlsRunnable)
    }

    private fun scheduleAutoHide() {
        handler.removeCallbacks(hideControlsRunnable)
        handler.postDelayed(hideControlsRunnable, 3500)
    }

    private fun applyAspectRatio() {
        if (videoWidth <= 0 || videoHeight <= 0) return
        val rootW = rootLayout.width
        val rootH = rootLayout.height
        if (rootW <= 0 || rootH <= 0) return

        val videoRatio = videoWidth.toFloat() / videoHeight.toFloat()
        val screenRatio = rootW.toFloat() / rootH.toFloat()
        val lp = surfaceView.layoutParams as FrameLayout.LayoutParams

        if (videoRatio > screenRatio) {
            lp.width = rootW
            lp.height = (rootW / videoRatio).toInt()
        } else {
            lp.height = rootH
            lp.width = (rootH * videoRatio).toInt()
        }
        lp.gravity = Gravity.CENTER
        surfaceView.layoutParams = lp
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        val path = intent.getStringExtra("path") ?: return finish()
        val key = intent.getByteArrayExtra("key") ?: return finish()

        try {
            val ds = ChunkedEncryptedMediaDataSource(File(path), key)
            dataSource = ds
            mediaPlayer = MediaPlayer().apply {
                setDataSource(ds)
                setDisplay(holder)
                setOnVideoSizeChangedListener { _, w, h ->
                    this@SecureVideoActivity.videoWidth = w
                    this@SecureVideoActivity.videoHeight = h
                    runOnUiThread { applyAspectRatio() }
                }
                setOnPreparedListener { mp ->
                    mp.start()
                    handler.post(updateRunnable)
                }
                setOnCompletionListener {
                    playPauseBtn.setImageResource(android.R.drawable.ic_media_play)
                    setControlsVisible(true)
                }
                prepareAsync()
            }
        } catch (_: Exception) {
            finish()
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        releasePlayer()
    }

    override fun onPause() {
        super.onPause()
        finish()
    }

    override fun onDestroy() {
        releasePlayer()
        super.onDestroy()
    }

    private fun releasePlayer() {
        handler.removeCallbacks(updateRunnable)
        handler.removeCallbacks(hideControlsRunnable)
        try {
            mediaPlayer?.stop()
            mediaPlayer?.release()
        } catch (_: Exception) {}
        mediaPlayer = null
        try {
            dataSource?.close()
        } catch (_: Exception) {}
        dataSource = null
    }

    private fun formatMs(ms: Int): String {
        val totalSec = ms / 1000
        val mins = totalSec / 60
        val secs = totalSec % 60
        return String.format("%02d:%02d", mins, secs)
    }
}
