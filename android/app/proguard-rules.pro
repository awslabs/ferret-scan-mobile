# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: Apache-2.0

# R8/ProGuard keep rules for the gomobile-bound engine.
#
# The mobile.aar (built by ../Makefile.android) ships two package namespaces that
# are reached only via JNI from the native libgojni.so, so R8's static analysis
# cannot see the references and would otherwise strip or rename them — crashing
# the native bridge at runtime:
#   - com.awslabs.ferretscan.gomobile.mobile.**  (the generated Mobile binding)
#   - go.**                                       (the gomobile/Seq support runtime)
# Verified against the packages inside libs/mobile.aar.
-keep class com.awslabs.ferretscan.gomobile.** { *; }
-keep class go.** { *; }

# Native method entry points called from Go across the JNI boundary.
-keepclasseswithmembernames class * {
    native <methods>;
}

# Room-generated database implementations, reached ONLY by reflection.
#
# Room resolves "<YourDatabase>_Impl" from the abstract class's canonical name at
# runtime and instantiates it with its no-argument constructor. R8 sees no static
# reference to that constructor, so it strips it — the class survives (correctly
# named) but can no longer be constructed, and the failure is:
#
#   RuntimeException: Failed to create an instance of class
#   androidx.work.impl.WorkDatabase_Impl.canonicalName
#
# …thrown from androidx.startup.InitializationProvider before any of our code runs,
# so the app dies on launch with no UI.
#
# This bites WorkManager, which uses Room internally for its job database (the
# scan reminder, SPEC §2.x). It is release-only — debug builds are not minified —
# so it cannot be caught by the unit tests or by running a debug build, only by
# launching a minified artifact. That is exactly the artifact a beta ships.
#
# Keep the generated implementations constructible. Scoped to Room's own supertypes
# rather than a blanket androidx keep, so it protects the mechanism (any Room
# database, including one we might add later) without disabling shrinking broadly.
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
-keep class androidx.room.RoomDatabase { *; }
# Room's generated DAOs and open-helper callbacks are likewise reflective.
-keep class * extends androidx.room.RoomOpenHelper$Delegate { *; }
-dontwarn androidx.room.paging.**
