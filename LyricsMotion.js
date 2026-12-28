.pragma library

// Animation control points and spring parameters adapted from Spicy Lyrics,
// https://github.com/Spikerko/spicy-lyrics (AGPL-3.0-or-later).
// Original authors: Spikerko and Spicy Lyrics contributors.
// This module reimplements interpolation and integration for Qt Quick.
function clamp(x, lo, hi) { return Math.max(lo, Math.min(hi, x)); }

// Natural cubic spline, matching cubic-spline used by the reference animator.
function spline(points, x) {
    x = clamp(x, points[0][0], points[points.length-1][0]);
    var n = points.length, a = [], b = [], c = [], d = [], z = [];
    for (var i = 0; i < n; ++i) { a[i]=0; b[i]=1; c[i]=0; d[i]=0; }
    for (i = 1; i < n-1; ++i) {
        var h0 = points[i][0]-points[i-1][0], h1 = points[i+1][0]-points[i][0];
        a[i]=h0; b[i]=2*(h0+h1); c[i]=h1;
        d[i]=6*((points[i+1][1]-points[i][1])/h1-(points[i][1]-points[i-1][1])/h0);
    }
    for (i=1; i<n; ++i) { var m=a[i]/b[i-1]; b[i]-=m*c[i-1]; d[i]-=m*d[i-1]; }
    z[n-1]=d[n-1]/b[n-1];
    for(i=n-2;i>=0;--i) z[i]=(d[i]-c[i]*z[i+1])/b[i];
    i=0; while(i<n-2 && x>points[i+1][0]) ++i;
    var h=points[i+1][0]-points[i][0], l=(points[i+1][0]-x)/h, r=(x-points[i][0])/h;
    return l*points[i][1]+r*points[i+1][1]+((l*l*l-l)*z[i]+(r*r*r-r)*z[i+1])*h*h/6;
}

function sample(progress, kind) {
    var p=clamp(progress,0,1), letter=kind==="letter", dot=kind==="dot";
    return {scale:spline([[0,dot?.75:.95],[.7,dot?1.03:(letter?1.175:1.0505)],[1,1]],p),
            y:spline([[0,dot?0:.01],[.9,dot?-.06:(letter?-1/56:-1/60)],[1,0]],p),
            glow:dot?spline([[0,0],[.6,1],[1,1]],p):spline([[0,0],[.15,1],[.6,1],[1,0]],p)};
}

// Calmer movement chosen after the stronger first pass. Gains scale the
// emphasis above the rest values only, so words still settle back to the
// normal size instead of accumulating a scale. 1 would keep the unamplified
// reference curve; these values roughly halve the previous bounce.
var SCALE_GAIN = {word: 1.15, letter: .6};
var LIFT_GAIN = {word: 1.6, letter: 1};
function energize(state, letter) {
    var scaleGain = letter ? SCALE_GAIN.letter : SCALE_GAIN.word;
    var liftGain = letter ? LIFT_GAIN.letter : LIFT_GAIN.word;
    return {scale: state.scale > 1 ? 1 + (state.scale - 1) * scaleGain : state.scale,
            y: state.y < 0 ? state.y * liftGain : state.y,
            glow: state.glow};
}

// Exact underdamped oscillator integration, in seconds, stable at any display Hz.
function spring(state, goal, frequency, damping, dt) {
    if (!state || dt > .3) return {value:goal, velocity:0};
    dt=clamp(dt,0,.3);
    var w=2*Math.PI*frequency, z=clamp(damping,.001,.999), wd=w*Math.sqrt(1-z*z);
    var y=state.value-goal, v=state.velocity, e=Math.exp(-z*w*dt), co=Math.cos(wd*dt), si=Math.sin(wd*dt);
    return {value:goal+e*(y*co+(v+z*w*y)/wd*si),
            velocity:e*(v*co-(z*w*v+w*w*y)/wd*si)};
}

function progress(position, start, end) { return clamp((position-start)/Math.max(.001,end-start),0,1); }
