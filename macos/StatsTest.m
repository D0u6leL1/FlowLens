#import "Monitor.h"
#import <assert.h>
@interface Monitor(Testing)
-(void)sample:(NSDictionary *)s at:(double)t;
@end
static NSDictionary *sample(long long n){
    return @{@"uploadTotal":@(n),@"downloadTotal":@(n*2),@"connections":@[
        @{@"id":@"1",@"chains":@[@"DIRECT",@"组"],@"rule":@"GeoIP",@"download":@(n*2),@"metadata":@{@"host":@"abc.test"}},
        @{@"id":@"2",@"chains":@[@"node",@"组"],@"rule":@"Match",@"upload":@(n),@"metadata":@{@"host":@"127.0.0.1",@"processPath":@"/Test/Example"}}
    ]};
}
int main(void){@autoreleasepool{
    Monitor *m=[Monitor new];
    [m handle:@"settings" body:@{@"Save":@NO,@"Stay":@YES}];
    assert(m.stay&&!m.save);
    [m sample:sample(1000) at:55];
    assert(!m.proxyTotal);
    [m sample:sample(1115) at:56];
    NSDictionary *d=[m handle:@"state" body:@{}];
    assert(m.proxyTotal==115);
    assert([d[@"Direct"][@"Down"] longLongValue]==230&&[d[@"Match"][@"Up"] longLongValue]==115);
    for(NSDictionary *r in d[@"Rows"])if([r[@"Path"] isEqual:@"proxy"]){
        assert([r[@"Host"] isEqual:@"未知域名"]);assert([r[@"Process"] isEqual:@"Example"]);
    }
    [m handle:@"pause" body:@{}];[m handle:@"pause" body:@{}];
    [m sample:sample(11000) at:59];
    assert(m.proxyTotal==115);
    [m sample:sample(100) at:60];
    [m sample:sample(200) at:61];
    [m sample:sample(500) at:80];d=[m handle:@"state" body:@{}];
    assert(m.proxyTotal==215&&[d[@"Gaps"] intValue]==2);
    [m handle:@"reset" body:@{}];assert(!m.proxyTotal);
    NSLog(@"Passed baseline / direct / fallback / host privacy / pause / restart / sleep / reset");
}return 0;}
