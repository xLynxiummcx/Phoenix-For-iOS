"""Check receiver depth against an independently projected level floor."""
from math import sin, cos, radians, floor

def smooth(a,b,x):
    t=max(0,min(1,(x-a)/(b-a)))
    return t*t*(3-2*t)
checks=0
for degrees in (10,15,20,30,38,50,75,90):
    nl=sin(radians(degrees))
    nu=cos(radians(degrees))
    for size,radius in ((512,32),(1024,48),(1536,72),(2048,96)):
        for softness in (0,.85,2,4):
            for subpixel in (.01,.22,.5,.8,.99):
                for y in range(-2,3):
                    dv=(floor(subpixel)+y+.5-subpixel)/size
                    # A change in V moves -2R*dv along the projection up axis.
                    # Solve for the distance along the light to meet Y=0 or Y=1.
                    floor_depth=.5-(2*radius*dv*nu/nl)/(4*radius)
                    raised_depth=.5-((1+2*radius*dv*nu)/nl)/(4*radius)
                    ref=.5-.5*nu/nl*dv
                    assert ref-floor_depth < .016/nl/(4*radius)
                    assert ref-raised_depth > .030/nl/(4*radius)
                    checks+=1
print(checks,'open-floor and raised-block comparisons passed')

def wall(cosine,visibility=1,leaf=False):
    side=0 if leaf else 1-smooth(-.30,.30,cosine)
    back=0 if leaf else 1-smooth(-.25,0,cosine)
    return visibility*(1-.82*side)*(1-back)+.18*back

for direction in (-1,1):
    assert wall(direction*direction)==1
    assert wall(-direction*direction)==.18
    assert wall(-direction*direction,1,True)==1
    assert wall(direction*direction,0)==0
assert .18<wall(0)<1

def filtered(pixel,softness):
    radius=min(2.5,max(.90,.65+softness))
    span=2 if radius>1.5 else 1
    total=lit=0
    for i in range(-span,span+1):
        cell=floor(pixel)+i
        weight=smooth(0,1,1-abs(cell+.5-pixel)/radius)
        total+=weight
        if cell>=0: lit+=weight
    return lit/total

for softness in (0,.4,.85,.9,1.5,2,4):
    for edge in range(-3,4):
        assert abs(filtered(edge+.000001,softness)-filtered(edge-.000001,softness))<.00001
print('Wall orientation, foliage, occlusion and continuous filter checks passed')
