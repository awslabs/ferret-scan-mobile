// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

plugins {
    id("com.android.application") version "9.3.1" apply false
    // AGP 9 provides built-in Kotlin (KGP 2.2.10) — the org.jetbrains.kotlin.android
    // plugin is removed (it's incompatible with AGP 9's new DSL and would collide
    // on the `kotlin` extension). The Compose compiler plugin is still applied
    // separately, pinned to the same Kotlin version AGP 9 bundles.
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10" apply false
}
