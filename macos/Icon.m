#import <Cocoa/Cocoa.h>
#import <arpa/inet.h>
int main(void){
@autoreleasepool{
NSMutableData *icns=[NSMutableData dataWithBytes:"icns0000" length:8];
NSArray *types=@[@"icp4",@"ic11",@"icp5",@"ic12",@"ic07",@"ic0D",@"ic08",@"ic0E",@"ic09",@"ic10"];
int idx=0;
for (NSNumber *val in @[@16,@32,@128,@256,@512])for(int scale=1;scale<=2;scale++){
    int w=val.intValue*scale;
    NSBitmapImageRep *im=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:w bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:im];
    CGContextRef c=NSGraphicsContext.currentContext.CGContext;
    CGContextScaleCTM(c,w/1024.,w/1024.);
    NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(94,94,836,836) xRadius:190 yRadius:190];
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c,CGSizeMake(0,-w*.016),w*.028,[NSColor colorWithWhite:0 alpha:.28].CGColor);
    [[NSColor colorWithSRGBRed:.08 green:.15 blue:.27 alpha:1] setFill];[shape fill];CGContextRestoreGState(c);
    NSGradient *g=[[NSGradient alloc]initWithStartingColor:[NSColor colorWithSRGBRed:.115 green:.24 blue:.36 alpha:1] endingColor:[NSColor colorWithSRGBRed:.065 green:.12 blue:.24 alpha:1]];
    [g drawInBezierPath:shape angle:-75];
    NSBezierPath *pulse=[NSBezierPath bezierPath];pulse.lineWidth=74;pulse.lineCapStyle=NSLineCapStyleRound;pulse.lineJoinStyle=NSLineJoinStyleRound;
    [pulse moveToPoint:NSMakePoint(240,457)];[pulse lineToPoint:NSMakePoint(365,457)];[pulse lineToPoint:NSMakePoint(460,695)];[pulse lineToPoint:NSMakePoint(584,329)];[pulse lineToPoint:NSMakePoint(672,567)];[pulse lineToPoint:NSMakePoint(784,567)];
    [[NSColor colorWithSRGBRed:.36 green:.93 blue:.8 alpha:1] setStroke];[pulse stroke];
    [pulse removeAllPoints];[pulse moveToPoint:NSMakePoint(240,620)];[pulse lineToPoint:NSMakePoint(310,620)];[pulse moveToPoint:NSMakePoint(714,404)];[pulse lineToPoint:NSMakePoint(784,404)];
    [[NSColor colorWithSRGBRed:.71 green:.76 blue:1 alpha:1] setStroke];[pulse stroke];
    [NSGraphicsContext restoreGraphicsState];
    NSData *b=[im representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    uint32_t len=htonl((uint32_t)b.length+8);
    [icns appendBytes:[types[idx++] UTF8String] length:4];
    [icns appendBytes:&len length:4];[icns appendData:b];
}
uint32_t total=htonl((uint32_t)icns.length);
[icns replaceBytesInRange:NSMakeRange(4,4) withBytes:&total];
if(![icns writeToFile:@"FlowLens.icns" atomically:YES])return 1;
}return 0;
}
