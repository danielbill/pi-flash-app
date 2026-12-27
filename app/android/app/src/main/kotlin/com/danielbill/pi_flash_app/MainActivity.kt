package com.danielbill.pi_flash_app

import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.danielbill.pi_flash_app/engine"
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "runtime.status" -> result.success(runtimeStatus())
                "runtime.install" -> {
                    Thread {
                        val r = RuntimeInstaller.install(applicationContext)
                        mainHandler.post { result.success(r.isSuccess) }
                    }.start()
                }
                "engine.start" -> {
                    EngineService.start(applicationContext)
                    result.success(true)
                }
                "engine.stop" -> {
                    EngineService.stop(applicationContext)
                    result.success(true)
                }
                "engine.info" -> result.success(engineInfo())
                else -> result.notImplemented()
            }
        }
    }

    private fun runtimeStatus(): Map<String, Any> {
        val ctx = applicationContext
        return mapOf(
            "installed" to RuntimeInstaller.isInstalled(ctx),
            "assetBytes" to RuntimeInstaller.assetBytes(ctx),
        )
    }

    private fun engineInfo(): Map<String, Any?> {
        val f = EngineService.bridgeInfoFile(this)
        if (!f.exists()) return mapOf("running" to false)
        return runCatching {
            val txt = f.readText()
            val m = Regex("\"(\\w+)\"\\s*:\\s*\"?([^\",}]+)\"?").findAll(txt).associate { it.groupValues[1] to it.groupValues[2] }
            mapOf(
                "running" to EngineService.running.get(),
                "port" to m["port"]?.toIntOrNull(),
                "token" to m["token"],
            )
        }.getOrElse { mapOf("running" to false) }
    }
}
