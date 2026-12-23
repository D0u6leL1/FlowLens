#import <Foundation/Foundation.h>
@interface Monitor:NSObject
@property(nonatomic,readonly) BOOL paused,stay,save,connected;
@property(nonatomic,readonly) NSString *folder;
@property(nonatomic,readonly) long long proxyTotal;
-(void)tick;
-(void)flush;
-(NSDictionary *)handle:(NSString *)action body:(NSDictionary *)body;
@end
