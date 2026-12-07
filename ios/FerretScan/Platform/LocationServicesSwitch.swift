// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import CoreLocation

/// Whether Location Services is switched on for this device.
///
/// The only thing this app asks Core Location. It requests no permission and never
/// asks where the device is. `CLLocationManager.locationServicesEnabled()` reports the device-wide
/// switch in Settings > Privacy & Security > Location Services, the one that decides
/// whether any app, the Camera included, can get a location at all (Apple: "Returns a
/// Boolean value indicating whether location services are enabled on the device",
/// developer.apple.com/documentation/corelocation/cllocationmanager/locationservicesenabled()).
///
/// The scan details screen uses the answer for one sentence. With the switch off the
/// camera cannot add a location to a new photo, so the screen can say so for certain
/// and leave out the steps for turning it off (CameraLocation.swift). With it on, the
/// photos decide.
///
/// Kept in this file alone, so that the app's whole use of Core Location is these lines.
enum LocationServicesSwitch {
    /// Off the main thread: the answer comes from another process and can take a
    /// moment, and the interface must not wait on it.
    static func isOn() async -> Bool {
        if let pinned = LaunchOptions.locationServices { return pinned }
        return await Task.detached(priority: .utility) {
            CLLocationManager.locationServicesEnabled()
        }.value
    }
}
#endif
