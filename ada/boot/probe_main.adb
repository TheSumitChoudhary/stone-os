with Boot_Trees; use Boot_Trees;
with Firmware_Result;
with Interfaces; use Interfaces;
function Probe_Main (Tree : System.Address) return Unsigned_32 is
   function Classify (Data : Blob) return Unsigned_32 is (Identity'Pos (Inspect (Data)));
   function Result is new Firmware_Result (Classify);
begin
   return Result (Tree);
end Probe_Main;
