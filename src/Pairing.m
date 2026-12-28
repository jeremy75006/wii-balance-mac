// SPDX-License-Identifier: GPL-2.0-or-later
// Réponse au code PIN d'après WiimotePair, Copyright 2024 Dolphin Emulator Project (GPL-2.0-or-later).
// https://github.com/dolphin-emu/WiimotePair
// La planche demande un code PIN fait des 6 octets de l'adresse Bluetooth du Mac, à l'envers. L'API publique
// (replyPINCode:) abîme les octets non-ASCII : on passe par les méthodes internes d'IOBluetooth, vérifiées à l'exécution.
#import "Pairing.h"
#import <IOBluetooth/IOBluetooth.h>

@interface IOBluetoothDevicePair (Interne)
- (void)setUserDefinedPincode:(BOOL)on;
- (NSUInteger)currentPairingType;
@end
@interface IOBluetoothDevice (Interne)
- (id)classicPeer;
- (void)remove;
@end
@protocol Coordinateur
+ (id)sharedInstance;
- (void)pairPeer:(id)peer forType:(NSUInteger)type withKey:(NSNumber *)key;
@end

static NSString *const kBoard = @"Nintendo RVL-WBC";

@interface Pairing () <IOBluetoothDeviceInquiryDelegate, IOBluetoothDevicePairDelegate>
@end

@implementation Pairing {
    IOBluetoothDeviceInquiry *_inquiry;
    IOBluetoothDevicePair *_pair;
    IOBluetoothDevice *_device;
    NSMutableSet<NSString *> *_asked;
    void (^_status)(NSString *);
    void (^_done)(NSString *_Nullable);
    BOOL _over;
}

- (void)startWithStatus:(void (^)(NSString *))status done:(void (^)(NSString *_Nullable))done {
    _status = status; _done = done; _asked = [NSMutableSet set];
    IOBluetoothHostController *host = IOBluetoothHostController.defaultController;
    if (!host || host.powerState != kBluetoothHCIPowerStateON) { [self finish:@"Le Bluetooth du Mac est éteint, ou l'accès au Bluetooth est refusé à Balance (Réglages > Confidentialité et sécurité > Bluetooth)."]; return; }
    _inquiry = [IOBluetoothDeviceInquiry inquiryWithDelegate:self];
    _inquiry.searchType = kIOBluetoothDeviceSearchClassic;
    _inquiry.inquiryLength = 30;
    _inquiry.updateNewDeviceNames = YES;
    IOReturn r = [_inquiry start];
    if (r != kIOReturnSuccess) { [self finish:[NSString stringWithFormat:@"La recherche Bluetooth n'a pas démarré (erreur 0x%x).", r]]; return; }
    _status(@"Recherche de la planche…");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 35 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self->_device) [self finish:@"Planche introuvable. Presse le bouton rouge SYNC (sous le cache des piles) juste après avoir lancé la recherche, et vérifie les piles."];
    });
}

- (void)finish:(NSString *)error {
    if (_over) return;
    _over = YES;
    [_inquiry stop]; _inquiry.delegate = nil; _pair.delegate = nil;
    _done(error);
}

- (void)consider:(IOBluetoothDevice *)d {
    if (_over || _device) return;
    if ([d.name hasPrefix:kBoard]) { [self pairWith:d]; return; }
    // Nom encore inconnu : on le demande aux périphériques de type manette seulement.
    BOOL joystick = d.deviceClassMajor == kBluetoothDeviceClassMajorPeripheral && d.deviceClassMinor == kBluetoothDeviceClassMinorPeripheral2Joystick;
    if (joystick && ![d.name hasPrefix:@"Nintendo"] && ![_asked containsObject:d.addressString]) {
        [_asked addObject:d.addressString];
        [d remoteNameRequest:self];
    }
}
- (void)deviceInquiryDeviceFound:(IOBluetoothDeviceInquiry *)s device:(IOBluetoothDevice *)d { [self consider:d]; }
- (void)deviceInquiryDeviceNameUpdated:(IOBluetoothDeviceInquiry *)s device:(IOBluetoothDevice *)d devicesRemaining:(uint32_t)n { [self consider:d]; }
- (void)deviceInquiryComplete:(IOBluetoothDeviceInquiry *)s error:(IOReturn)e aborted:(BOOL)a { for (IOBluetoothDevice *d in s.foundDevices) [self consider:d]; }
- (void)remoteNameRequestComplete:(IOBluetoothDevice *)d status:(IOReturn)status { [self consider:d]; }

- (void)pairWith:(IOBluetoothDevice *)d {
    _device = d;
    [_inquiry stop];
    _status(@"Planche trouvée, appairage…");
    double wait = 0.3;
    if (d.isPaired && [d respondsToSelector:@selector(remove)]) { [d remove]; wait = 1.5; }   // ancien appairage de cette planche
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_pair = [IOBluetoothDevicePair pairWithDevice:d];
        self->_pair.delegate = self;
        if ([self->_pair respondsToSelector:@selector(setUserDefinedPincode:)]) [self->_pair setUserDefinedPincode:YES];
        IOReturn r = [self->_pair start];
        if (r != kIOReturnSuccess) [self finish:[NSString stringWithFormat:@"L'appairage n'a pas démarré (erreur 0x%x). Réessaie.", r]];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self->_over) { [self->_pair stop]; [self finish:@"L'appairage a pris trop de temps. Presse de nouveau SYNC et réessaie."]; }
    });
}

- (void)devicePairingPINCodeRequest:(id)sender {
    BluetoothDeviceAddress host;
    if (IOBluetoothNSStringToDeviceAddress(IOBluetoothHostController.defaultController.addressAsString, &host) != kIOReturnSuccess) { [self finish:@"Adresse Bluetooth du Mac illisible."]; return; }
    BluetoothPINCode pin = {0};
    for (int i = 0; i < 6; i++) pin.data[i] = host.data[5 - i];
    Class c = NSClassFromString(@"IOBluetoothCoreBluetoothCoordinator");
    id shared = [c respondsToSelector:@selector(sharedInstance)] ? [(Class<Coordinateur>)c sharedInstance] : nil;
    if ([shared respondsToSelector:@selector(pairPeer:forType:withKey:)] && [_device respondsToSelector:@selector(classicPeer)]
        && [_pair respondsToSelector:@selector(currentPairingType)]) {
        uint64_t key = 0;
        memcpy(&key, pin.data, 6);
        [shared pairPeer:_device.classicPeer forType:_pair.currentPairingType withKey:@(key)];
    } else {
        [_pair replyPINCode:6 PINCode:&pin];
    }
}
- (void)devicePairingUserConfirmationRequest:(id)sender numericValue:(BluetoothNumericValue)n { [_pair replyUserConfirmation:NO]; }
- (void)devicePairingFinished:(id)sender error:(IOReturn)e {
    if (e != kIOReturnSuccess) { [self finish:[NSString stringWithFormat:@"macOS a refusé l'appairage (erreur 0x%x). Presse de nouveau SYNC et réessaie.", e]]; return; }
    _status(@"Appairée, connexion…");
    IOBluetoothDevice *d = _device;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!d.isConnected) [d openConnection:nil];
        [self finish:nil];
    });
}

+ (void)disconnectBoard {
    for (IOBluetoothDevice *d in IOBluetoothDevice.pairedDevices)
        if ([d.name hasPrefix:kBoard] && d.isConnected) [d closeConnection];
}
@end
