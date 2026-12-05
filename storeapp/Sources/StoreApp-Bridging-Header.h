//
//  StoreApp-Bridging-Header.h
//  AltContainer integrated store (rebuild 8.1.0)
//
//  Exposes AltSign (AltStore's signing/account library), the
//  modern ldid signer (9.4.8) and the idevice Rust FFI
//  (StikDebug's device library) to Swift.
//

#import <Foundation/Foundation.h>
#import <AltSign/AltSign.h>

#import "LdidSigner.h"

#include "idevice.h"
