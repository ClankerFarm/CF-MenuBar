// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

#ifndef CFMENU_CORE_AUDIO_TAP_COMPAT_H
#define CFMENU_CORE_AUDIO_TAP_COMPAT_H

#import <Foundation/Foundation.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CFMenuTapMode) {
    CFMenuTapModeStereoMixdown,
    CFMenuTapModeStereoGlobalExcluding,
    CFMenuTapModeDeviceStream,
};

// Early Sonoma lacks the Swift convenience initializers, even though the SDK
// marks them available in 14.0. Keep the class lookup and its ObjC messages
// inside the feature's 14.4 path so dyld can still load the executable.
static inline CATapDescription * _Nullable CFMenuPrivateTapDescription(
    CFMenuTapMode mode, NSArray<NSNumber *> *processes, NSString * _Nullable deviceUID,
    NSString * _Nullable name, CATapMuteBehavior muteBehavior)
    API_AVAILABLE(macos(14.4)) {
    Class tapClass = NSClassFromString(@"CATapDescription");
    CATapDescription *description = nil;
    switch (mode) {
        case CFMenuTapModeStereoMixdown:
            description = [[tapClass alloc] initStereoMixdownOfProcesses:processes];
            break;
        case CFMenuTapModeStereoGlobalExcluding:
            description = [[tapClass alloc] initStereoGlobalTapButExcludeProcesses:processes];
            break;
        case CFMenuTapModeDeviceStream:
            if (!deviceUID) return nil;
            description = [[tapClass alloc] initWithProcesses:processes andDeviceUID:deviceUID withStream:0];
            break;
    }

    if (name) description.name = name;
    description.privateTap = YES;
    description.muteBehavior = muteBehavior;
    return description;
}

static inline NSUUID * _Nullable CFMenuCreatePrivateTap(
    CFMenuTapMode mode, NSArray<NSNumber *> *processes, NSString * _Nullable deviceUID,
    NSString * _Nullable name, CATapMuteBehavior muteBehavior, AudioObjectID *tapID)
    NS_SWIFT_NAME(createPrivateAudioTap(_:processes:deviceUID:name:muteBehavior:id:))
    API_AVAILABLE(macos(14.4)) {
    CATapDescription *description = CFMenuPrivateTapDescription(mode, processes, deviceUID, name, muteBehavior);
    NSUUID *uuid = description.UUID;
    if (!uuid) return nil;
    AudioObjectID tap = kAudioObjectUnknown;
    if (AudioHardwareCreateProcessTap(description, &tap) != noErr || tap == kAudioObjectUnknown) return nil;
    *tapID = tap;
    return uuid;
}

NS_ASSUME_NONNULL_END

#endif
