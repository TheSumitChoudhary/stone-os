with Boot_Trees;
with Interfaces;
with System;
generic
   with function Classify (Data : Boot_Trees.Blob) return Interfaces.Unsigned_32;
function Firmware_Result (Tree : System.Address) return Interfaces.Unsigned_32;
