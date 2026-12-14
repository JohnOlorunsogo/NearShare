package dev.nearshare.near_share

import android.nfc.cardemulation.HostApduService
import android.os.Bundle

/**
 * Android Host Card Emulation (HCE) service for tap-to-pair.
 * Responds to ISO 7816-4 `SELECT AID (F04E5348415245)` with the latest
 * Rust-encoded CBOR proximity bootstrap payload + `0x90 0x00` status word.
 */
class NearShareHceService : HostApduService() {
    companion object {
        @Volatile
        var bootstrapPayload: ByteArray? = null

        private val SELECT_APDU_PREFIX = byteArrayOf(0x00, 0xA4.toByte(), 0x04, 0x00)
        private val SW_OK = byteArrayOf(0x90.toByte(), 0x00)
        private val SW_NOT_FOUND = byteArrayOf(0x6A, 0x82.toByte())
    }

    override fun processCommandApdu(commandApdu: ByteArray?, extras: Bundle?): ByteArray {
        if (commandApdu == null || commandApdu.size < 4) {
            return SW_NOT_FOUND
        }
        val isSelect = commandApdu[0] == SELECT_APDU_PREFIX[0] &&
            commandApdu[1] == SELECT_APDU_PREFIX[1] &&
            commandApdu[2] == SELECT_APDU_PREFIX[2] &&
            commandApdu[3] == SELECT_APDU_PREFIX[3]
        if (!isSelect) return SW_NOT_FOUND

        val payload = bootstrapPayload ?: return SW_NOT_FOUND
        return payload + SW_OK
    }

    override fun onDeactivated(reason: Int) {
        // No persistent session state to clear.
    }
}
