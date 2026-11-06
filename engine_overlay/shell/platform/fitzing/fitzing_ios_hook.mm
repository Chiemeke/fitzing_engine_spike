// iOS Fitzing cold-start + root-isolate hooks (spike + product apps).
#import <Foundation/Foundation.h>

#include <atomic>
#include <string>

#include "flutter/shell/platform/fitzing/fitzing_dart_module.h"
#include "flutter/shell/platform/fitzing/fitzing_isolate_hook.h"

namespace {

constexpr const char* kExpectedEngine =
    "425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb";

std::atomic_flag g_fzbc_once = ATOMIC_FLAG_INIT;
std::atomic_flag g_dbc_once = ATOMIC_FLAG_INIT;

NSString* ApplicationSupportRoot() {
  NSArray<NSString*>* paths = NSSearchPathForDirectoriesInDomains(
      NSApplicationSupportDirectory, NSUserDomainMask, YES);
  return paths.firstObject;
}

// path_provider writes under Application Support/<bundleId>/ on some OS
// versions and directly under Application Support/ on others. Probe both,
// using the running app's bundle id (spike or product).
NSArray<NSString*>* SupportRoots() {
  NSString* support = ApplicationSupportRoot();
  if (support.length == 0) {
    return @[];
  }
  NSMutableArray<NSString*>* roots = [NSMutableArray arrayWithObject:support];
  NSString* bid = [[NSBundle mainBundle] bundleIdentifier];
  if (bid.length > 0) {
    [roots addObject:[support stringByAppendingPathComponent:bid]];
  }
  return roots;
}

}  // namespace

extern "C" void FitzingTryApplyStagedPatchOnIOS() {
  @autoreleasepool {
    if (g_fzbc_once.test_and_set()) {
      return;
    }
    NSArray<NSString*>* roots = SupportRoots();
    if (roots.count == 0) {
      NSLog(@"[Fitzing] no Application Support path");
      return;
    }

    for (NSString* root in roots) {
      NSString* path =
          [root stringByAppendingPathComponent:@"staged.fitzingpatch"];
      if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        continue;
      }
      NSLog(@"[Fitzing] trying staged patch at %@", path);
      const bool ok = fitzing::TryApplyStagedPatchAtColdStart(
          path.fileSystemRepresentation, kExpectedEngine);
      NSLog(@"[Fitzing] cold-start apply %@", ok ? @"OK" : @"FAILED");
      return;
    }
    NSLog(@"[Fitzing] no staged.fitzingpatch under %@", roots.firstObject);
  }
}

extern "C" void FitzingOnRootIsolateCreated() {
  @autoreleasepool {
    if (g_dbc_once.test_and_set()) {
      return;
    }
    NSArray<NSString*>* roots = SupportRoots();
    for (NSString* root in roots) {
      NSString* dbc =
          [root stringByAppendingPathComponent:@"staged.fitzingdbc"];
      if (![[NSFileManager defaultManager] fileExistsAtPath:dbc]) {
        continue;
      }
      NSString* titleOut =
          [root stringByAppendingPathComponent:@"fitzing_patched_title.txt"];
      NSLog(@"[Fitzing] loading Dart bytecode %@", dbc);
      std::string err;
      const bool ok = fitzing::TryLoadStagedDartBytecode(
          dbc.fileSystemRepresentation, titleOut.fileSystemRepresentation,
          &err);
      NSString* errFile =
          [root stringByAppendingPathComponent:@"fitzing_dbc_error.txt"];
      if (ok) {
        [[NSFileManager defaultManager] removeItemAtPath:errFile error:nil];
        NSLog(@"[Fitzing] Dart bytecode apply OK");
      } else {
        NSString* detail = err.empty()
                               ? @"(no detail)"
                               : [NSString stringWithUTF8String:err.c_str()];
        [detail writeToFile:errFile
                 atomically:YES
                   encoding:NSUTF8StringEncoding
                      error:nil];
        NSLog(@"[Fitzing] Dart bytecode apply FAILED: %@", detail);
      }
      return;
    }
    NSLog(@"[Fitzing] no staged.fitzingdbc (UI interpreter idle)");
  }
}
