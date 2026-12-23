-(void)runChecks{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        NSDictionary *s=[self->_monitor handle:@"state" body:@{}];
        fprintf(stderr,"Connected=%d quota=%d seconds=%lld rows=%lu proxy=%lld direct=%lld\n",self->_monitor.connected,s[@"Quota"]!=nil,[s[@"Seconds"] longLongValue],(unsigned long)[s[@"Rows"] count],self->_monitor.proxyTotal,[s[@"Direct"][@"Down"] longLongValue]+[s[@"Direct"][@"Up"] longLongValue]);
        [self->_web evaluateJavaScript:@"(()=>{let el=document.querySelector('#status span');let info=[el.innerText,document.querySelector('#elapsed').innerText,document.querySelector('#graph').width,document.body.scrollWidth<=innerWidth];document.querySelector('[data-v=Process]').click();document.querySelector('[data-v=all]').click();document.querySelector('#gear').click();info.push(document.querySelector('#settings').open,document.querySelector('#first').innerText);document.querySelector('#settings').close();document.querySelector('#pause').click();return info})()" completionHandler:^(id value,NSError *err){NSLog(@"Dashboard %@ error %@",value,err);}];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,7*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        NSDictionary *s=[self->_monitor handle:@"state" body:@{}];[self->_monitor flush];
        BOOL saved=[NSFileManager.defaultManager fileExistsAtPath:s[@"File"]];
        fprintf(stderr,"Pause=%d saved=%d\n",self->_monitor.paused,saved);
        if(self->_monitor.paused)[self pause:nil];
        [self->_web evaluateJavaScript:@"document.querySelector('#reset').click();document.querySelector('#yes').click()" completionHandler:^(id v,NSError *e){if(e)NSLog(@"reset error %@",e);}];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,9*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        NSDictionary *s=[self->_monitor handle:@"state" body:@{}];
        NSLog(@"After reset seconds=%@, paused=%@, connected=%@",s[@"Seconds"],s[@"Paused"],s[@"Connected"]);
        [NSApp terminate:nil];
    });
}
-(void)demoChecks{
    [_window setContentSize:NSMakeSize(1230,810)];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        [self->_web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *im,NSError *e){
            if(!im){NSLog(@"Snapshot failed %@",e);[NSApp terminate:nil];return;}
            NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];
            [[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@"preview.png" atomically:YES];
            [self->_web evaluateJavaScript:@"document.querySelector('[data-v=match]').click();document.querySelector('#csv').click();document.querySelector('#total').innerText" completionHandler:^(id s,NSError *err){NSLog(@"Filtered %@ %@",s,err);}];
        }];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{[NSApp terminate:nil];});
}
