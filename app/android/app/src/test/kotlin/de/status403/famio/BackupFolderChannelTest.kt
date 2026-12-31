package de.status403.famio

import java.io.FileNotFoundException
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Test

class BackupFolderChannelTest {
    @Test
    fun errorsAsDartKnowsThem() {
        assertEquals("gone", BackupFolderChannel.code(BackupFolderChannel.Gone()))
        assertEquals("gone", BackupFolderChannel.code(SecurityException("no grant")))
        assertEquals(
            "full",
            BackupFolderChannel.code(IOException("write failed: ENOSPC (No space left on device)")),
        )
        assertEquals(
            "full",
            BackupFolderChannel.code(IOException("write failed", Exception("ENOSPC"))),
        )
        assertEquals("failed", BackupFolderChannel.code(FileNotFoundException("a.famiobackup")))
    }
}
