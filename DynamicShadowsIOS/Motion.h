#pragma once
#include <math.h>
#include <stdbool.h>

// Stop at the panel's minimum resolution. Zero ends the allocation loop.
static inline unsigned dsSmallerMap(unsigned size){
    if(size<=256) return 0;
    return size<512?256:size/2;
}

// Bedrock's model translations are section origins relative to the camera.
// Remove the whole-section displacement when draw order changes.
static inline float dsTravel(float previous,float current){
    float delta=remainderf(previous,16.f)-remainderf(current,16.f);
    float travel=delta-16.f*roundf(delta/16.f);
    return fabsf(travel)<.0001f?0:travel;
}
// Carry the last light-space grid through a camera-relative origin change.
static inline float dsGridShift(float relative,float step){
    return relative-step*roundf(relative/step);
}
static inline bool dsSameFrame(unsigned long long serial,unsigned long long prior,double elapsed){
    return serial && serial==prior && elapsed>=0 && elapsed<.2;
}
// Reject an isolated incomplete pass while stationary. Bound the hold so
// a real scene change or a removed block cannot leave a persistent shadow.
static inline bool dsHoldMap(unsigned oldSolid,unsigned newSolid,unsigned oldCutout,unsigned newCutout,
                             float motion,double age,bool alreadyHeld){
    return !alreadyHeld && motion<.001f && age>=0 && age<.10 &&
        ((oldSolid && !newSolid) || (oldSolid>=8 && newSolid<oldSolid/2) ||
         (oldCutout>=2 && !newCutout));
}
static inline bool dsValidOrigin(const float *v){
    return fabsf(v[3]-1)<.001f && fabsf(v[0])<65536 && fabsf(v[1])<65536 && fabsf(v[2])<65536;
}
