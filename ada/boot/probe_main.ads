with Interfaces;
with System;
function Probe_Main (Tree : System.Address) return Interfaces.Unsigned_32 with
   Export,
   Convention => C,
   External_Name => "stone_inspect_tree";
