#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include "PanelLayout.h"

// Render edits immediately. Only Apply & save changes the on-disk settings.
static NSString *settingsPath;
static NSDictionary *factorySettings;
static UIColor *gray(int n){return [UIColor colorWithWhite:n/255. alpha:1];}
static UIFont *face(float size,BOOL bold){
    return [UIFont systemFontOfSize:size weight:bold?UIFontWeightBold:UIFontWeightMedium];
}
static UILabel *label(UIView *host,CGRect frame,NSString *title,float size,BOOL bold){
    UILabel *l=[[UILabel alloc] initWithFrame:frame];
    l.text=title; l.textColor=UIColor.whiteColor; l.font=face(size,bold);
    l.adjustsFontSizeToFitWidth=YES; l.minimumScaleFactor=.78;
    [host addSubview:l];
    return l;
}
static UIButton *button(UIView *host,CGRect frame,NSString *title,id target,SEL action){
    UIButton *b=[UIButton buttonWithType:UIButtonTypeCustom];
    b.frame=frame; b.titleLabel.font=face(13,YES);
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:gray(155) forState:UIControlStateHighlighted];
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [host addSubview:b];
    return b;
}
static UIImage *markImage(void){
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22,22),NO,0);
    [UIColor.whiteColor setFill];
    UIBezierPath *half=[UIBezierPath bezierPathWithArcCenter:CGPointMake(11,11) radius:9
        startAngle:M_PI_2 endAngle:3*M_PI_2 clockwise:YES];
    [half closePath]; [half fill];
    UIRectFill(CGRectMake(14,4,1.6,14)); UIRectFill(CGRectMake(18,7,1.6,8));
    UIImage *img=UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
static UIImage *thumbImage(void){
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12,12),NO,0);
    [UIColor.whiteColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,12,12)] fill];
    UIImage *img=UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

typedef struct { const char *key,*title; float low,high,step; const char *unit; } DSRow;
static const DSRow rows[5][6]={
    {{"enabled","Shadows"},{"preset","Quality"},{"shadow_res","Resolution",256,2048,256},
     {"shadow_distance","Distance",8,160,1," blk"},{"shadow_softness","Softness",0,4,.05},{"depth_bias","Depth bias",0,6,.05}},
    {{"day_cycle","Day cycle"},{"moon_shadows","Moon shadows"},{"azimuth","Heading",0,360,1,"°"},
     {"elevation","Elevation",1,90,1,"°"},{"sun_tilt","Path tilt",-90,90,1,"°"}},
    {{"strength","Darkness",0,1,.01},{"tint_red","Red tint",0,1,.005},{"tint_green","Green tint",0,1,.005},{"tint_blue","Blue tint",0,1,.005}},
    {{"fade_start","Fade start",0,.99,.01},{"light_fade","Near lights",0,1,.01},{"cave_fade","Underground",0,1,.01},{"fog_fade","In fog",0,1,.01}},
    {{"gui_scale","Size",80,140,5,"%"},{"gui_opacity","Opacity",40,100,1,"%"},{"gui_corner","Position"},{"gui_margin","Edge gap",0,48,1," pt"}}
};
static float clipped(NSDictionary *values,NSString *key,float low,float high){
    return fmaxf(low,fminf(high,[values[key] floatValue]));
}
@interface DSOverlay : UIView {
    UIButton *launcher;
    UIView *panel,*footer;
    UIScrollView *list;
    UILabel *status,*state;
    NSMutableDictionary *draft;
    NSDictionary *saved;
    NSMutableArray<UIButton *> *tabs;
    NSInteger tab;
    BOOL expanded;
}
@end
@implementation DSOverlay
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:point withEvent:event];
    return hit==self?nil:hit;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if(!(self=[super initWithFrame:frame])) return nil;
    self.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.backgroundColor=UIColor.clearColor;
    self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    draft=[config mutableCopy];
    saved=[draft copy];
    UIImage *mark=markImage();
    launcher=button(self,CGRectMake(0,0,44,44),@"",self,@selector(openPanel));
    launcher.accessibilityLabel=@"Open Dynamic Shadows";
    [launcher setImage:mark forState:UIControlStateNormal];
    launcher.backgroundColor=gray(10); launcher.layer.cornerRadius=9;
    launcher.layer.borderWidth=.5; launcher.layer.borderColor=gray(82).CGColor;
    panel=[UIView new]; panel.hidden=YES; panel.clipsToBounds=YES;
    panel.backgroundColor=gray(10); panel.layer.cornerRadius=9;
    [self addSubview:panel];
    UIImageView *icon=[[UIImageView alloc] initWithImage:mark];
    icon.frame=CGRectMake(12,12,22,22); [panel addSubview:icon];
    label(panel,CGRectMake(42,5,230,21),@"Dynamic Shadows",17,YES);
    status=label(panel,CGRectMake(42,24,234,17),@"Waiting for terrain",11.5,NO);
    status.textColor=gray(198);
    UIButton *close=button(panel,CGRectMake(278,0,46,44),@"×",self,@selector(closePanel));
    close.accessibilityLabel=@"Close Dynamic Shadows"; close.titleLabel.font=[UIFont systemFontOfSize:22 weight:UIFontWeightLight];
    tabs=[NSMutableArray array];
    NSArray *names=@[@"Quality",@"Lighting",@"Color",@"Fading",@"GUI"];
    int x[]={9,75,148,202,267,315};
    for(int i=0;i<5;i++){
        UIButton *b=button(panel,CGRectMake(x[i],44,x[i+1]-x[i],34),names[i],self,@selector(selectTab:));
        b.tag=i; [tabs addObject:b];
    }
    UIView *rule=[[UIView alloc] initWithFrame:CGRectMake(10,77,304,1)];
    rule.backgroundColor=gray(82); [panel addSubview:rule];
    list=[UIScrollView new]; list.delaysContentTouches=NO;
    list.showsVerticalScrollIndicator=YES;
    [panel addSubview:list];
    footer=[UIView new]; [panel addSubview:footer];
    UIView *line=[[UIView alloc] initWithFrame:CGRectMake(10,0,304,1)];
    line.backgroundColor=gray(82); [footer addSubview:line];
    UIButton *reset=button(footer,CGRectMake(11,7,65,36),@"Reset",self,@selector(resetDraft));
    reset.backgroundColor=gray(33); reset.layer.cornerRadius=5;
    state=label(footer,CGRectMake(79,6,120,38),@"Saved",12,NO);
    state.textColor=gray(198); state.textAlignment=NSTextAlignmentCenter;
    UIButton *save=button(footer,CGRectMake(202,7,111,36),@"Apply & save",self,@selector(applyDraft));
    save.layer.cornerRadius=5; save.backgroundColor=UIColor.whiteColor;
    [save setTitleColor:gray(10) forState:UIControlStateNormal];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect safe=UIEdgeInsetsInsetRect(self.bounds,self.safeAreaInsets);
    CGFloat w=safe.size.width,h=safe.size.height;
    if(w<1 || h<1) return;
    int corner=clipped(draft,@"gui_corner",0,3);
    CGFloat gap=clipped(draft,@"gui_margin",0,48);
    CGFloat scale=clipped(draft,@"gui_scale",80,140)/100.;
    DSPanelLayout layout=panelLayout(w,h,corner,gap,scale);
    CGFloat height=layout.height;
    panel.bounds=CGRectMake(0,0,324,height);
    panel.center=CGPointMake(safe.origin.x+layout.x,safe.origin.y+layout.y);
    panel.transform=CGAffineTransformMakeScale(layout.scale,layout.scale);
    list.frame=CGRectMake(0,81,324,height-132);
    footer.frame=CGRectMake(0,height-50,324,50);
    launcher.center=CGPointMake(safe.origin.x+((corner&1)?w-gap-22:gap+22),
                                safe.origin.y+((corner&2)?h-gap-22:gap+22));
    panel.alpha=clipped(draft,@"gui_opacity",40,100)/100.;
    launcher.alpha=MAX(.65,panel.alpha);
}
- (void)refreshStatus {
    if(!expanded) return;
    double now=nowSeconds();
    @synchronized(config){
        status.text=!metalReady?@"Metal unavailable":
           !shadowsEnabled?@"Shadows off":
           failureReason && now-lastFailure<2?failureReason:
           now-lastTerrain>2 || !lastTerrain?@"Waiting for terrain":
           now-lastReceiver>2 || !lastReceiver?@"Terrain found  /  No shadow receiver":
           !setting(@"day_cycle",0,1)?@"Terrain detected  /  Fixed light":
           phaseTime && now-phaseTime<.5?@"Terrain detected  /  Sky clock":
           lastSkyTime && now-lastSkyTime<3?@"Terrain detected  /  Sky tracking":
           @"Terrain detected  /  No recent sky";
    }
}
- (void)openPanel {
    expanded=YES;
    [self refreshStatus]; [self rebuild];
    [self setNeedsLayout]; [self layoutIfNeeded];
    launcher.hidden=YES; panel.hidden=NO;
    if(!UIAccessibilityIsReduceMotionEnabled()){
        CGRect target=panel.frame;
        CALayer *layer=panel.layer;
        CABasicAnimation *move=[CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue=[NSValue valueWithCGPoint:launcher.center];
        move.toValue=[NSValue valueWithCGPoint:panel.center]; move.duration=.19;
        CABasicAnimation *grow=[CABasicAnimation animationWithKeyPath:@"transform.scale"];
        grow.fromValue=@(44/324.); grow.toValue=@(target.size.width/324); grow.duration=.19;
        [layer addAnimation:move forKey:@"expandPosition"]; [layer addAnimation:grow forKey:@"expandSize"];
    }
}
- (void)closePanel {
    expanded=NO; panel.hidden=YES; launcher.hidden=NO;
}
- (void)selectTab:(UIButton *)sender {
    tab=sender.tag; [self rebuild];
}
- (void)changed {
    @synchronized(config){
        [config setDictionary:draft];
        shadowsEnabled=setting(@"enabled",0,1)>0;
        cycleEnabled=setting(@"day_cycle",0,1)>0;
    }
    state.text=[draft isEqualToDictionary:saved]?@"Saved":@"Live preview";
    [self refreshStatus];
}
- (void)resetDraft {
    if(tab==4){
        for(int i=0;i<4;i++){
            NSString *key=@(rows[4][i].key);
            draft[key]=factorySettings[key];
        }
    }else draft=[factorySettings mutableCopy];
    [self changed]; [self rebuild]; [self setNeedsLayout];
}
- (void)applyDraft {
    NSMutableString *ini=[NSMutableString stringWithString:@"[Shadows]\n"];
    for(NSString *key in [draft.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [ini appendFormat:@"%@=%@\n",key,[draft[key] stringValue]];
    NSError *error=nil;
    if(![ini writeToFile:settingsPath atomically:YES encoding:NSUTF8StringEncoding error:&error]){
        state.text=@"Save failed"; report(error.localizedDescription); return;
    }
    saved=[draft copy];
    [self changed];
    report([NSString stringWithFormat:@"Saved shadows=%@ resolution=%@ distance=%@ strength=%@ cycle=%@",
        draft[@"enabled"],draft[@"shadow_res"],draft[@"shadow_distance"],draft[@"strength"],draft[@"day_cycle"]]);
}
- (void)updateValue:(UILabel *)value row:(DSRow)r {
    float n=[draft[@(r.key)] floatValue];
    value.text=[NSString stringWithFormat:@"%@%@",[NSString stringWithFormat:r.step>=1?@"%.0f":r.step<.009f?@"%.3f":@"%.2f",n],r.unit?@(r.unit):@""];
}
- (void)slide:(UISlider *)sender {
    DSRow r=rows[tab][sender.tag];
    float n=r.low+roundf((sender.value-r.low)/r.step)*r.step;
    sender.value=n;
    draft[@(r.key)]=@(roundf(sender.value*1000)/1000);
    if(tab==1 && sender.tag==3){
        // Elevation is a fixed-light control. Reflect that mode in the switch.
        draft[@"day_cycle"]=@0;
        for(UIView *row in list.subviews) if(row.tag==102)
            for(UIView *item in row.subviews) if([item isKindOfClass:UISwitch.class] && item.tag==0)
                [(UISwitch *)item setOn:NO animated:YES];
    }
    UILabel *value=(UILabel *)[sender.superview viewWithTag:101];
    [self updateValue:value row:r];
    [self changed];
    if(!strcmp(r.key,"gui_opacity")) [self setNeedsLayout];
}
- (void)finishSliding { [self setNeedsLayout]; }
- (void)toggle:(UISwitch *)sender {
    draft[@(rows[tab][sender.tag].key)]=@(sender.on?1:0);
    [self changed];
}
- (void)preset:(UIButton *)sender {
    int sizes[]={512,1024,1536,2048}, distances[]={32,48,72,96};
    draft[@"preset"]=@(sender.tag);
    draft[@"shadow_res"]=@(sizes[sender.tag]); draft[@"shadow_distance"]=@(distances[sender.tag]);
    [self changed]; [self rebuild];
}
- (void)nextCorner {
    draft[@"gui_corner"]=@(([draft[@"gui_corner"] intValue]+1)&3);
    [self changed]; [self rebuild]; [self setNeedsLayout];
}
- (void)rebuild {
    for(UIView *v in list.subviews) if(v.tag==102) [v removeFromSuperview];
    list.contentOffset=CGPointZero;
    for(UIButton *b in tabs){
        BOOL selected=b.tag==tab;
        b.titleLabel.font=face(13,selected);
        b.accessibilityTraits=UIAccessibilityTraitButton|(selected?UIAccessibilityTraitSelected:0);
        [b setTitleColor:selected?UIColor.whiteColor:gray(198) forState:UIControlStateNormal];
        UIView *underline=[b viewWithTag:99];
        if(!underline){
            underline=[[UIView alloc] initWithFrame:CGRectMake(5,31,b.bounds.size.width-10,2)];
            underline.tag=99; underline.backgroundColor=UIColor.whiteColor;
            underline.userInteractionEnabled=NO; [b addSubview:underline];
        }
        underline.hidden=!selected;
    }
    int count=0;
    for(int i=0;i<6 && rows[tab][i].key;i++){
        DSRow r=rows[tab][i];
        NSString *key=@(r.key),*title=@(r.title);
        UIView *row=[[UIView alloc] initWithFrame:CGRectMake(8,38*i+1,308,36)];
        row.tag=102; [list addSubview:row]; count++;
        label(row,CGRectMake(6,0,91,36),title,13,YES);
        if([key isEqual:@"preset"]){
            NSArray *levels=@[@"Fast",@"Balanced",@"High",@"Ultra"];
            int x[]={68,113,196,252,307};
            for(int j=0;j<4;j++){
                UIButton *b=button(row,CGRectMake(x[j],2,x[j+1]-x[j]-2,32),levels[j],self,@selector(preset:));
                b.tag=j; b.layer.cornerRadius=5;
                BOOL selected=[draft[key] intValue]==j;
                b.backgroundColor=selected?UIColor.whiteColor:UIColor.clearColor;
                [b setTitleColor:selected?gray(10):gray(198) forState:UIControlStateNormal];
                b.accessibilityTraits=UIAccessibilityTraitButton|(selected?UIAccessibilityTraitSelected:0);
            }
        }else if([key isEqual:@"gui_corner"]){
            NSArray *names=@[@"Top left",@"Top right",@"Bottom left",@"Bottom right"];
            UIButton *b=button(row,CGRectMake(142,1,162,34),[names[[draft[key] intValue]&3] stringByAppendingString:@"   ›"],self,@selector(nextCorner));
            b.backgroundColor=gray(33); b.layer.cornerRadius=5;
        }else if(!r.step){
            row.layer.cornerRadius=5; row.backgroundColor=gray(33);
            UISwitch *toggle=[UISwitch new]; toggle.center=CGPointMake(277,18);
            toggle.transform=CGAffineTransformMakeScale(.82,.82);
            toggle.onTintColor=UIColor.whiteColor; toggle.thumbTintColor=gray(15);
            toggle.on=[draft[key] boolValue]; toggle.tag=i; toggle.accessibilityLabel=title;
            [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
            [row addSubview:toggle];
        }else{
            UISlider *slider=[[UISlider alloc] initWithFrame:CGRectMake(109,0,132,36)];
            slider.minimumValue=r.low; slider.maximumValue=r.high;
            slider.value=[draft[key] floatValue]; slider.tag=i; slider.accessibilityLabel=title;
            slider.minimumTrackTintColor=UIColor.whiteColor; slider.maximumTrackTintColor=gray(82);
            [slider setThumbImage:thumbImage() forState:UIControlStateNormal];
            [slider addTarget:self action:@selector(slide:) forControlEvents:UIControlEventValueChanged];
            [slider addTarget:self action:@selector(finishSliding) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
            [row addSubview:slider];
            UILabel *value=label(row,CGRectMake(245,0,57,36),@"",12,NO);
            value.font=[UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
            value.textAlignment=NSTextAlignmentRight; value.tag=101;
            [self updateValue:value row:r];
        }
    }
    list.contentSize=CGSizeMake(324,count*38);
    [list flashScrollIndicators];
}
@end

static UIWindow *visibleGameWindow(NSArray<UIWindow *> *windows){
    UIWindow *visible=nil;
    for(UIWindow *window in windows){
        if(window.hidden || window.alpha<=0 || !window.rootViewController ||
           window.windowLevel!=UIWindowLevelNormal || CGRectIsEmpty(window.bounds)) continue;
        if(window.isKeyWindow) return window;
        if(!visible) visible=window;
    }
    return visible;
}
static UIWindow *gameWindow(void){
    UIApplication *app=UIApplication.sharedApplication;
    if(app.applicationState!=UIApplicationStateActive) return nil;
    UIWindow *candidate=nil;
    for(UIScene *scene in app.connectedScenes){
        if(![scene isKindOfClass:UIWindowScene.class]) continue;
        if(scene.activationState!=UISceneActivationStateForegroundActive) continue;
        UIWindow *window=visibleGameWindow(((UIWindowScene *)scene).windows);
        if(window.isKeyWindow) return window;
        if(!candidate) candidate=window;
    }
    if(candidate) return candidate;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIWindow *legacy=visibleGameWindow(app.windows);
    if(legacy.windowScene && legacy.windowScene.activationState!=UISceneActivationStateForegroundActive)
        return nil;
    return legacy;
#pragma clang diagnostic pop
}
static void attachPanel(void){
    static DSOverlay *overlay;
    UIWindow *window=gameWindow();
    if(!window) return;
    if(!overlay) overlay=[[DSOverlay alloc] initWithFrame:window.bounds];
    if(overlay.superview!=window){
        overlay.frame=window.bounds; [window addSubview:overlay]; [overlay setNeedsLayout];
        report(@"Dynamic Shadows panel attached");
    }
    if(window.subviews.lastObject!=overlay && !window.rootViewController.presentedViewController)
        [window bringSubviewToFront:overlay];
    [overlay refreshStatus];
}
static void installPanel(void){
    dispatch_async(dispatch_get_main_queue(),^{
        for(NSString *name in @[UIApplicationDidBecomeActiveNotification,
                               UISceneDidActivateNotification,UIWindowDidBecomeKeyNotification]){
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil
                queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){
                    dispatch_async(dispatch_get_main_queue(),^{attachPanel();});
                }];
        }
        attachPanel();
        NSTimer *timer=[NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *unused){attachPanel();}];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    });
}
