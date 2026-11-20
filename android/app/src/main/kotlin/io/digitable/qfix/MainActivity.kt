package io.digitable.qfix

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.*
import android.os.Build
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private val CHANNEL = "io.digitable.qfix/usb_printer"
    private val ACTION_USB_PERMISSION = "io.digitable.qfix.USB_PERMISSION"

    private var pendingResult: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private var pendingDevice: UsbDevice? = null

    private val usbReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_USB_PERMISSION) {
                synchronized(this) {
                    val device: UsbDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
                    }

                    val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    val targetDev = device ?: pendingDevice
                    if (granted && targetDev != null) {
                        if (pendingBytes != null && pendingResult != null) {
                            sendBytesToDevice(targetDev, pendingBytes!!, pendingResult!!)
                            pendingBytes = null
                            pendingResult = null
                            pendingDevice = null
                        }
                    } else {
                        pendingResult?.error("PERMISSION_DENIED", "USB Permission was denied by user", null)
                        pendingResult = null
                        pendingBytes = null
                        pendingDevice = null
                    }
                }
            }
        }
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val filter = IntentFilter(ACTION_USB_PERMISSION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(usbReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(usbReceiver, filter)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            val usbManager = getSystemService(Context.USB_SERVICE) as UsbManager

            when (call.method) {
                "getUsbDevices" -> {
                    try {
                        val deviceList = mutableListOf<Map<String, Any?>>()
                        for ((_, device) in usbManager.deviceList) {
                            val name = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                device.productName ?: "USB Device (${device.deviceName})"
                            } else {
                                "USB Device (${device.deviceName})"
                            }
                            val manufacturer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                device.manufacturerName ?: ""
                            } else {
                                ""
                            }
                            deviceList.add(
                                mapOf(
                                    "name" to name,
                                    "deviceName" to device.deviceName,
                                    "vendorId" to device.vendorId,
                                    "productId" to device.productId,
                                    "deviceId" to device.deviceId,
                                    "manufacturer" to manufacturer,
                                    "hasPermission" to usbManager.hasPermission(device)
                                )
                            )
                        }
                        result.success(deviceList)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }

                "printTspl" -> {
                    try {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("EMPTY_DATA", "No data to print", null)
                            return@setMethodCallHandler
                        }

                        val vendorId = call.argument<Int>("vendorId")
                        val productId = call.argument<Int>("productId")

                        var targetDevice: UsbDevice? = null
                        if (vendorId != null && productId != null) {
                            for ((_, dev) in usbManager.deviceList) {
                                if (dev.vendorId == vendorId && dev.productId == productId) {
                                    targetDevice = dev
                                    break
                                }
                            }
                        }

                        // If no specific vendorId matched, pick the first connected USB device
                        if (targetDevice == null && usbManager.deviceList.isNotEmpty()) {
                            targetDevice = usbManager.deviceList.values.first()
                        }

                        if (targetDevice == null) {
                            result.error("NO_DEVICE", "No USB printer connected. Please check OTG cable.", null)
                            return@setMethodCallHandler
                        }

                        if (!usbManager.hasPermission(targetDevice)) {
                            pendingResult = result
                            pendingBytes = bytes
                            pendingDevice = targetDevice

                            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                            } else {
                                PendingIntent.FLAG_UPDATE_CURRENT
                            }
                            val intent = Intent(ACTION_USB_PERMISSION).apply {
                                setPackage(packageName)
                            }
                            val permissionIntent = PendingIntent.getBroadcast(this, 0, intent, flags)
                            usbManager.requestPermission(targetDevice, permissionIntent)
                        } else {
                            sendBytesToDevice(targetDevice, bytes, result)
                        }
                    } catch (e: Exception) {
                        result.error("PRINT_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun sendBytesToDevice(device: UsbDevice, bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            val usbManager = getSystemService(Context.USB_SERVICE) as UsbManager
            var connection: UsbDeviceConnection? = null
            try {
                connection = usbManager.openDevice(device)
                if (connection == null) {
                    runOnUiThread {
                        result.error("OPEN_FAILED", "Could not open USB connection to printer. Please grant permission or replug cable.", null)
                    }
                    return@Thread
                }

                // Find bulk OUT endpoint across all interfaces
                var targetInterface: UsbInterface? = null
                var outEndpoint: UsbEndpoint? = null

                for (i in 0 until device.interfaceCount) {
                    val iface = device.getInterface(i)
                    for (j in 0 until iface.endpointCount) {
                        val ep = iface.getEndpoint(j)
                        if (ep.direction == UsbConstants.USB_DIR_OUT && ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK) {
                            targetInterface = iface
                            outEndpoint = ep
                            break
                        }
                    }
                    if (outEndpoint != null) break
                }

                // Fallback: If no bulk OUT endpoint found, try any OUT endpoint
                if (outEndpoint == null) {
                    for (i in 0 until device.interfaceCount) {
                        val iface = device.getInterface(i)
                        for (j in 0 until iface.endpointCount) {
                            val ep = iface.getEndpoint(j)
                            if (ep.direction == UsbConstants.USB_DIR_OUT) {
                                targetInterface = iface
                                outEndpoint = ep
                                break
                            }
                        }
                        if (outEndpoint != null) break
                    }
                }

                if (targetInterface == null || outEndpoint == null) {
                    connection.close()
                    runOnUiThread {
                        result.error("NO_ENDPOINT", "No writable USB endpoint found on printer", null)
                    }
                    return@Thread
                }

                val claimed = connection.claimInterface(targetInterface, true)
                if (!claimed) {
                    connection.close()
                    runOnUiThread {
                        result.error("CLAIM_FAILED", "Could not claim USB interface", null)
                    }
                    return@Thread
                }

                // Write bytes in chunks
                val chunkSize = 4096
                var offset = 0
                var allSuccess = true

                while (offset < bytes.size) {
                    val length = Math.min(chunkSize, bytes.size - offset)
                    val chunk = ByteArray(length)
                    System.arraycopy(bytes, offset, chunk, 0, length)
                    val written = connection.bulkTransfer(outEndpoint, chunk, length, 5000)
                    if (written < 0) {
                        allSuccess = false
                        break
                    }
                    offset += length
                }

                connection.releaseInterface(targetInterface)
                connection.close()

                runOnUiThread {
                    if (allSuccess) {
                        result.success(true)
                    } else {
                        result.error("TRANSFER_FAILED", "Error transferring data to USB printer", null)
                    }
                }
            } catch (e: Exception) {
                connection?.close()
                runOnUiThread {
                    result.error("IO_ERROR", e.message, null)
                }
            }
        }.start()
    }

    override fun onDestroy() {
        super.onDestroy()
        try {
            unregisterReceiver(usbReceiver)
        } catch (_: Exception) {}
    }
}
