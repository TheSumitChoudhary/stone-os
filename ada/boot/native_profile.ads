with Interfaces;
with System;
function Native_Profile (Tree : System.Address) return Interfaces.Unsigned_32 with
   Export,
   Convention => C,
   External_Name => "stone_native_profile";
