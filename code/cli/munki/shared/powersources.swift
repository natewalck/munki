//
//  powersources.swift
//  munki
//
//  Copyright 2024-2026 The Munki Project. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//       https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.

import Foundation
import IOKit.ps
import IOKit.pwr_mgt

// The IOKit Power Source and Power Management APIs are not very Swift-friendly.
// This post https://forums.developer.apple.com/forums/thread/712711 helped with
// getting these relatively safe

/// Returns the current power source
func getPowerSource() -> String? {
    guard
        let powerSourcesInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
        let powerSource = IOPSGetProvidingPowerSourceType(powerSourcesInfo)?.takeRetainedValue()
    else {
        return nil
    }
    return powerSource as String
}

/// Returns a boolean to indicate if the machine is on AC power
func onACPower() -> Bool {
    return getPowerSource() == kIOPMACPowerKey
}

/// Returns a boolean to indicate if the machine is on battery power
func onBatteryPower() -> Bool {
    return getPowerSource() == kIOPMBatteryPowerKey
}

/// Returns the description of the internal battery, or nil if there isn't one
private func internalBatteryDescription() -> [String: Any]? {
    guard
        let powerSourcesInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
        let powerSources = IOPSCopyPowerSourcesList(powerSourcesInfo)?.takeRetainedValue() as [CFTypeRef]?
    else {
        return nil
    }
    for powerSource in powerSources {
        if let description = IOPSGetPowerSourceDescription(powerSourcesInfo, powerSource)?
            .takeUnretainedValue() as? [String: Any],
            description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        {
            return description
        }
    }
    return nil
}

/// Returns battery charge percentage, or 0 if there is no internal battery
func getBatteryPercentage() -> Int {
    return internalBatteryDescription()?[kIOPSCurrentCapacityKey] as? Int ?? 0
}

/// Determine if this Mac has a power source of 'InternalBattery'
func hasInternalBattery() -> Bool {
    return internalBatteryDescription() != nil
}
