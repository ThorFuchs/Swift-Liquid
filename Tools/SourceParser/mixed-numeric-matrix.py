#!/usr/bin/env python3
# Exact mathematical oracle: Python integer arithmetic on IEEE 754 bit patterns.
import json, math, struct, sys
from fractions import Fraction
ints=[-(2**63),-(2**63)+1,-(2**53)-2,-(2**53)-1,-(2**53),-(2**53)+1,-2,-1,0,1,2,2**53-1,2**53,2**53+1,2**53+2,2**63-2,2**63-1]
floats=[0.0,-0.0,math.nextafter(0.0,1.0),math.nextafter(0.0,-1.0),-1.5,1.5,-0.5,0.5,float(2**53),float(-(2**53)),math.nextafter(float(2**53),math.inf),math.nextafter(float(2**53),-math.inf),math.nextafter(float(-(2**53)),math.inf),math.nextafter(float(-(2**53)),-math.inf),float(2**63),math.nextafter(float(2**63),-math.inf),math.nextafter(float(2**63),math.inf),float(-(2**63)),math.nextafter(float(-(2**63)),math.inf),math.nextafter(float(-(2**63)),-math.inf),sys.float_info.max,-sys.float_info.max]
out=[]
for i in ints:
 for d in floats:
  exact=Fraction.from_float(d); cmp=(Fraction(i)>exact)-(Fraction(i)<exact)
  bits=struct.unpack('>Q',struct.pack('>d',d))[0]
  out.append({'id':f'{i}/{bits:016x}','integer':str(i),'floatBits':f'{bits:016x}','expectedOrder':cmp,'ratioNumerator':str(exact.numerator),'ratioDenominator':str(exact.denominator)})
print(json.dumps(out,separators=(',',':')))
