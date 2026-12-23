#import "Monitor.h"
#import <curl/curl.h>
#import <unistd.h>
#import <arpa/inet.h>
#import <sys/stat.h>

typedef long long I;
static NSString *str(id x) {return [x isKindOfClass:NSString.class]?x:@"";}
static I num(id x) {return [x isKindOfClass:NSNumber.class]?[x longLongValue]:0;}
static double seconds(void){return NSDate.date.timeIntervalSince1970;}
static NSString *clean(id x) {
    NSString *s=[[str(x) componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@""];
    return s.length>256?[s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,255)]]:s;
}
static NSString *stamp(NSDate *date,NSString *fmt){
    NSDateFormatter *f=[NSDateFormatter new]; f.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat=fmt;return [f stringFromDate:date];
}
static NSString *vergeDir(void){
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"];
}
static NSString *capture(NSString *s,NSString *pattern) {
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionAnchorsMatchLines error:nil];
    NSTextCheckingResult *r=[re firstMatchInString:s options:0 range:NSMakeRange(0,s.length)];
    return r?[s substringWithRange:[r rangeAtIndex:1]]:nil;
}
// Read only the numeric counters for the selected local profile.
static NSDictionary *quotaSnapshot(NSString **identity) {
    NSString *s=[NSString stringWithContentsOfFile:[vergeDir() stringByAppendingPathComponent:@"profiles.yaml"] encoding:NSUTF8StringEncoding error:nil];
    if(!s.length)return nil;
    s=[s stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    NSString *uid=capture(s,@"^current:[ \\t]*['\"]?([\\w-]+)");
    if(!uid)return nil;
    for(NSString *part in [s componentsSeparatedByString:@"\n- uid:"]) {
        if(![capture(part,@"\\A[ \\t]*['\"]?([\\w-]+)") isEqual:uid])continue;
        NSMutableDictionary *q=[NSMutableDictionary new];
        for(NSString *name in @[@"upload",@"download",@"total",@"updated"]){
            NSString *v=capture(part,[NSString stringWithFormat:@"^[ \\t]+%@:[ \\t]*(\\d+)",name]);
            if(!v)return nil;q[name]=@(v.longLongValue);
        }
        if(!num(q[@"total"]))return nil;
        *identity=uid;return @{@"Used":@(num(q[@"upload"])+num(q[@"download"])),@"Total":q[@"total"],@"Updated":q[@"updated"]};
    }
    return nil;
}

static size_t receiveBytes(char *ptr,size_t size,size_t nmemb,void *ctx){
    NSMutableData *buf=(__bridge NSMutableData *)ctx;size_t n=size*nmemb;
    if(n+buf.length>32*1024*1024)return 0;[buf appendBytes:ptr length:n];return n;
}
static NSDictionary *readStats(NSString *endpoint,NSString *secret,BOOL *denied){
    BOOL unixSocket=[endpoint hasPrefix:@"/"];
    if(unixSocket){
        struct stat f;
        if(lstat(endpoint.fileSystemRepresentation,&f)||!S_ISSOCK(f.st_mode))return nil;
    }
    CURL *c=curl_easy_init();if(!c)return nil;
    NSMutableData *buf=[NSMutableData data];struct curl_slist *headers=NULL;
    NSString *url=unixSocket?@"http://localhost/connections":[NSString stringWithFormat:@"http://127.0.0.1:%@/connections",endpoint];
    curl_easy_setopt(c,CURLOPT_URL,url.UTF8String);
    curl_easy_setopt(c,CURLOPT_PROXY,"");
    curl_easy_setopt(c,CURLOPT_NOSIGNAL,1L);
    curl_easy_setopt(c,CURLOPT_CONNECTTIMEOUT_MS,600L);
    curl_easy_setopt(c,CURLOPT_TIMEOUT_MS,2200L);
    curl_easy_setopt(c,CURLOPT_WRITEFUNCTION,receiveBytes);
    curl_easy_setopt(c,CURLOPT_WRITEDATA,(__bridge void*)buf);
    if(unixSocket)curl_easy_setopt(c,CURLOPT_UNIX_SOCKET_PATH,endpoint.fileSystemRepresentation);
    else if(secret.length){
        headers=curl_slist_append(NULL,[[@"Authorization: Bearer " stringByAppendingString:secret] UTF8String]);
        curl_easy_setopt(c,CURLOPT_HTTPHEADER,headers);
    }
    CURLcode result=curl_easy_perform(c);long status=0;
    curl_easy_getinfo(c,CURLINFO_RESPONSE_CODE,&status);
    curl_easy_cleanup(c);curl_slist_free_all(headers);
    if(status==401||status==403)*denied=YES;
    if(result!=CURLE_OK||status!=200)return nil;
    id obj=[NSJSONSerialization JSONObjectWithData:buf options:0 error:nil];
    if(![obj isKindOfClass:NSDictionary.class]||![obj[@"uploadTotal"] isKindOfClass:NSNumber.class]||![obj[@"downloadTotal"] isKindOfClass:NSNumber.class])return nil;
    if(obj[@"connections"]&&obj[@"connections"]!=NSNull.null&&![obj[@"connections"] isKindOfClass:NSArray.class])return nil;
    return obj;
}
static NSMutableDictionary *counter(void){return [@{@"Up":@0,@"Down":@0} mutableCopy];}
static void add(NSMutableDictionary *b,I up,I down){b[@"Up"]=@(num(b[@"Up"])+up);b[@"Down"]=@(num(b[@"Down"])+down);}
static I sum(NSDictionary *b){return num(b[@"Up"])+num(b[@"Down"]);}
static NSString *route(NSDictionary *c){
    id chain=c[@"chains"];NSString *first=[chain isKindOfClass:NSArray.class]?str([chain firstObject]).uppercaseString:@"";
    if([first isEqual:@"DIRECT"])return @"direct";
    if(!first.length||[@[@"REJECT",@"REJECT-DROP",@"COMPATIBLE",@"PASS"] containsObject:first])return @"other";
    return @"proxy";
}
static NSString *domain(NSDictionary *m) {
    NSString *h=clean(m[@"host"]).lowercaseString;
    if(!h.length)h=clean(m[@"sniffHost"]).lowercaseString;
    h=[h stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]];
    struct in_addr address;
    if(!h.length||[h rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/:@?# \\"]].location!=NSNotFound||inet_pton(AF_INET,h.UTF8String,&address)==1)return @"未知域名";
    return h;
}
@interface Monitor()
@property(nonatomic,readwrite) BOOL paused,stay,save,connected;
@property(nonatomic,readwrite) NSString *folder;
@end
@implementation Monitor{
    NSMutableDictionary *_rows,*_totals;
    NSMutableArray *_chart;
    NSDictionary *_previous,*_quota,*_initial;
    NSString *_lastEndpoint,*_secret,*_quotaID,*_file,*_message,*_fileError;
    double _start,_elapsed,_at,_lastSave,_lastQuota;
    I _up,_down,_gaps,_port;
    NSUInteger _generation;
    BOOL _fetching;
}
-(instancetype)init{
    if((self=[super init])){
        _folder=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/FlowLens/Reports"];
        _save=YES;
#ifdef FLOW_TEST
        _folder=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
#endif
        [self reset];
    }return self;
}
-(void)reset{
    _generation++;_paused=NO;_connected=NO;_start=_elapsed=_at=_gaps=_lastQuota=0;
    _lastEndpoint=_quotaID=nil;_message=_fileError=@"";_previous=_quota=_initial=nil;
    _file=[_folder stringByAppendingPathComponent:[NSString stringWithFormat:@"FlowLens-%@-%@.txt",stamp(NSDate.date,@"yyyyMMdd-HHmmss"),[NSUUID.UUID.UUIDString substringToIndex:6]]];
    _rows=[NSMutableDictionary new];_chart=[NSMutableArray new];_totals=[NSMutableDictionary new];
    for(NSString *k in @[@"Proxy",@"Direct",@"Match",@"Kernel",@"Other"])_totals[k]=counter();
    _lastSave=seconds();
}
-(I)proxyTotal{return sum(_totals[@"Proxy"]);}
-(void)gap{
    if(_previous)_gaps++;
    _previous=nil;
}
// The first snapshot only establishes a baseline. Pauses, sleep and reconnects break the interval.
-(void)sample:(NSDictionary *)x at:(double)t{
    I u=num(x[@"uploadTotal"]),d=num(x[@"downloadTotal"]);double dt=t-_at;
    if(!_start)_start=t;
    if(dt<=0||dt>10||u<_up||d<_down)[self gap];
    BOOL valid=_previous!=nil;
    if(valid){_elapsed+=dt;add(_totals[@"Kernel"],u-_up,d-_down);}
    I p=0,q=0;NSMutableDictionary *next=[NSMutableDictionary new];
    NSArray *list=[x[@"connections"] isKindOfClass:NSArray.class]?x[@"connections"]:@[];
    for(NSDictionary *c in list){
        if(![c isKindOfClass:NSDictionary.class])continue;
        NSString *uid=str(c[@"id"]);if(!uid.length||next[uid])continue;
        I up=num(c[@"upload"]),down=num(c[@"download"]);
        next[uid]=@[@(up),@(down)];
        if(!valid)continue;
        NSArray *old=_previous[uid];
        I du=MAX(0,up-num(old[0])),dd=MAX(0,down-num(old[1]));
        if(!(du+dd))continue;
        NSDictionary *m=[c[@"metadata"] isKindOfClass:NSDictionary.class]?c[@"metadata"]:@{};
        NSString *path=route(c),*host=domain(m),*proc=clean(m[@"process"]).lastPathComponent,*rule=clean(c[@"rule"]);
        if(!proc.length)proc=clean(m[@"processPath"]).lastPathComponent;
        if(!proc.length)proc=@"未知进程";
        if([path isEqual:@"proxy"]){
            p+=du+dd;add(_totals[@"Proxy"],du,dd);
            if([rule.lowercaseString isEqual:@"match"])add(_totals[@"Match"],du,dd);
        }else if([path isEqual:@"direct"]){q+=du+dd;add(_totals[@"Direct"],du,dd);}
        else add(_totals[@"Other"],du,dd);
        NSArray *key=@[path,host,proc,rule];
        if(_rows.count>=30000&&!_rows[key]){
            host=@"其他域名（超过 3 万项）";proc=@"—";if(![rule.lowercaseString isEqual:@"match"])rule=@"—";
            key=@[path,host,proc,rule];
        }
        if(!_rows[key])_rows[key]=[@{@"Path":path,@"Host":host,@"Process":proc,@"Rule":rule} mutableCopy];
        add(_rows[key],du,dd);
    }
    if(valid){
        [_chart addObject:@{@"Time":@((I)(t*1000)),@"Proxy":@(p/dt),@"Direct":@(q/dt)}];
        if(_chart.count>1801)[_chart removeObjectAtIndex:0];
    }
    _previous=next;_up=u;_down=d;_at=t;
}
-(void)tick{
    if(_paused||_fetching)return;
    _fetching=YES;
    NSUInteger g=_generation;
    I port=_port;
    NSString *secret=_secret,*recent=_lastEndpoint;
    BOOL wantQuota=!port&&seconds()-_lastQuota>=15;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{@autoreleasepool{
        NSMutableOrderedSet *options=[NSMutableOrderedSet new];
        if(port)[options addObject:@(port).stringValue];
        else{
            if(recent)[options addObject:recent];
            [options addObject:[NSString stringWithFormat:@"/var/run/clash-verge-service/users/%u/verge-mihomo.sock",getuid()]];
            [options addObject:[NSTemporaryDirectory() stringByAppendingPathComponent:@"verge-mihomo.sock"]];
            [options addObjectsFromArray:@[@"9097",@"9090"]];
        }
        NSDictionary *snap=nil;NSString *chosen=nil;BOOL denied=NO;
        for(NSString *endpoint in options){
            snap=readStats(endpoint,port?secret:nil,&denied);
            if(snap){chosen=endpoint;break;}
        }
        NSString *qid=nil;
        BOOL readQuota=wantQuota&&[chosen hasPrefix:@"/"];
        NSDictionary *quota=readQuota?quotaSnapshot(&qid):nil;
        double t=seconds();
        dispatch_async(dispatch_get_main_queue(),^{
            self->_fetching=NO;if(self->_generation!=g)return;
            self.connected=(snap!=nil);
            if(!snap){
                [self gap];
                self->_message=denied?@"本机控制接口需要授权，请在设置中填写端口和 Secret。":@"未连接到 Clash，请启动 Clash Verge 或指定本机控制端口。";
            }else{
                if(![chosen isEqual:self->_lastEndpoint])[self gap];
                self->_lastEndpoint=chosen;self->_message=@"";
                [self sample:snap at:t];
                if(readQuota){
                    self->_lastQuota=t;
                    if(![qid isEqual:self->_quotaID]||num(quota[@"Used"])<num(self->_initial[@"Used"]))self->_initial=quota;
                    self->_quota=quota;self->_quotaID=qid;
                }else if(![chosen hasPrefix:@"/"]){self->_quota=self->_initial=nil;self->_quotaID=nil;self->_lastQuota=0;}
            }
            if(t-self->_lastSave>=30)[self flush];
        });
    }});
}
-(void)flush{
    _lastSave=seconds();
    if(!_save||!_start)return;
    NSMutableString *txt=[NSMutableString stringWithFormat:@"FlowLens · 本机流量报告\n开始 %@    截至 %@    有效采样 %lld 秒    中断 %lld 次\n",stamp([NSDate dateWithTimeIntervalSince1970:_start],@"yyyy-MM-dd HH:mm:ss"),stamp(NSDate.date,@"yyyy-MM-dd HH:mm:ss"),(I)_elapsed,_gaps];
    NSDictionary *names=@{@"Kernel":@"内核合计",@"Proxy":@"代理",@"Direct":@"直连",@"Match":@"其中兜底代理",@"Other":@"其他已捕获连接"};
    for(NSString *k in @[@"Kernel",@"Proxy",@"Direct",@"Match",@"Other"]){
        NSDictionary *b=_totals[k];
        [txt appendFormat:@"%@    %.3f MB    上传 %.3f MB    下载 %.3f MB\n",names[k],sum(b)/1e6,num(b[@"Up"])/1e6,num(b[@"Down"])/1e6];
    }
    if(_quota)[txt appendFormat:@"订阅快照 %@    全账号已用 %.3f / %.3f GiB\n",stamp([NSDate dateWithTimeIntervalSince1970:num(_quota[@"Updated"])],@"MM-dd HH:mm"),num(_quota[@"Used"])/1073741824.,num(_quota[@"Total"])/1073741824.];
    [txt appendString:@"\n短连接可能漏计。以下按收发字节数合计排序。\n出口\t域名\t进程\t规则\t上传字节\t下载字节\n"];
    NSArray *list=[_rows.allValues sortedArrayUsingComparator:^NSComparisonResult(id a,id b){return [@(sum(b)) compare:@(sum(a))];}];
    for(NSDictionary *r in list)[txt appendFormat:@"%@\t%@\t%@\t%@\t%@\t%@\n",@{@"proxy":@"代理",@"direct":@"直连",@"other":@"其他"}[r[@"Path"]],r[@"Host"],r[@"Process"],r[@"Rule"],r[@"Up"],r[@"Down"]];
    BOOL ok=[[NSFileManager defaultManager] createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil]&&[txt writeToFile:_file atomically:YES encoding:NSUTF8StringEncoding error:nil];
    _fileError=ok?@"":@"报告保存失败，请尝试导出 CSV。";
}
-(NSDictionary *)handle:(NSString *)action body:(NSDictionary *)b{
    if([action isEqual:@"pause"]){_paused=!_paused;_generation++;_previous=nil;[self flush];}
    if([action isEqual:@"reset"]){[self flush];[self reset];}
    if([action isEqual:@"settings"]){
        I port=num(b[@"Port"]);NSString *secret=port?str(b[@"Secret"]):@"";
        if(port<0||port>65535||secret.length>2048||[secret rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound)
            return @{@"error":@"请检查端口和密钥。"};
        if(port==_port&&port&&[b[@"KeepSecret"] boolValue]&&!secret.length)secret=_secret;
        if(port!=_port||![str(_secret) isEqual:str(secret)]){[self flush];_port=port;_secret=secret;[self reset];}
        _stay=[b[@"Stay"] boolValue];_save=[b[@"Save"] boolValue];_fileError=@"";
    }
    NSString *src=[_lastEndpoint hasPrefix:@"/"]?@"Clash Verge · 本地套接字":[@"127.0.0.1:" stringByAppendingString:str(_lastEndpoint)];
    NSMutableDictionary *v=[@{@"Connected":@(_connected),@"Paused":@(_paused),@"Save":@(_save),@"Stay":@(_stay),@"Start":@((I)(_start*1000)),@"Seconds":@((I)_elapsed),@"Gaps":@(_gaps),@"Port":@(_port),@"HasSecret":@(_secret.length>0),@"Source":src,@"Folder":_folder,@"File":_file,@"FileError":_fileError,@"Problem":_message,@"Rows":_rows.allValues,@"Chart":_chart} mutableCopy];
    if(_quota)v[@"Quota"]=_quota;if(_initial)v[@"Initial"]=_initial;
    [v addEntriesFromDictionary:_totals];return v;
}
@end
