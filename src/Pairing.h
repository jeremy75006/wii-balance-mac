// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/// Appaire une Wii Balance Board dont on vient de presser le bouton rouge SYNC.
@interface Pairing : NSObject
/// À appeler sur le fil principal. `status` reçoit l'avancement ; `done` reçoit nil si tout va bien.
- (void)startWithStatus:(void (^)(NSString *))status done:(void (^)(NSString *_Nullable error))done;
/// Coupe la liaison, ce qui éteint la planche.
+ (void)disconnectBoard;
@end
NS_ASSUME_NONNULL_END
