package io.github.kichikuou.xsystem4

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class LanSnapshotClientTest {
    @Test fun digestMatchesServerProtocol() {
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", LanSnapshotClient.sha("abc".toByteArray()))
    }
    @Test fun rejectsUnencryptedRealSaveChannel() {
        assertThrows(IllegalArgumentException::class.java) {
            LanSnapshotClient("http://192.168.1.20:8765", "token", "rance10", "pc", true)
        }
    }
    @Test fun rejectsCleartextPublicHostAndCredentialedUrl() {
        assertThrows(IllegalArgumentException::class.java) {
            LanSnapshotClient("http://8.8.8.8:8765", "token", "alicehub-lan-test", "synthetic-v1", true)
        }
        assertThrows(IllegalArgumentException::class.java) {
            LanSnapshotClient("https://user@192.168.1.20:8765", "token", "rance10", "pc")
        }
    }
}
