// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

package com.awslabs.ferretscan

import android.content.Context
import java.io.File

/**
 * Dev-only sample data, mirroring the iOS app's `-seedDemo` launch hook.
 *
 * The iOS app writes a self-contained demo folder into its temp dir so previews
 * and UI tests can exercise the scanner without the system folder picker; it is
 * compiled out of Release builds. This is the Android equivalent, gated behind
 * BuildConfig.DEBUG at the call site so it never ships in a release build.
 *
 * NOTE: the secret-like values here are AWS-reserved *documentation* example
 * values (the same AKIAIOSFODNN7EXAMPLE key AWS uses in its own docs), not real
 * secrets — they exist only so the demo has something for the scanner to detect.
 */
object SampleData {

    /**
     * Write the demo files into a real directory under the app cache and return
     * its path. The finder can walk this path directly (no SAF import needed),
     * because it is already a filesystem path the process owns.
     */
    fun write(context: Context): String {
        val dir = File(context.cacheDir, "SampleDocs")
        dir.deleteRecursively()
        dir.mkdirs()

        val files = linkedMapOf(
            "contacts.csv" to "name,email,card\nJordan,jordan@example.com,5500-0000-0000-0004\n",
            "config.yaml" to "db:\n  password: hunter2\n",
            "secrets.json" to "{\"apiKey\":\"AKIAIOSFODNN7EXAMPLE\"}\n", // gitleaks:allow
            "plain.txt" to "ordinary harmless text\n",
            "archive.zip" to "PK\u0003\u0004binary",   // skipped (unsupported)
            "clip.mkv" to "\u0000\u0000video bytes",     // skipped (unsupported)
        )
        for ((name, body) in files) {
            File(dir, name).writeText(body)
        }
        return dir.absolutePath
    }
}
