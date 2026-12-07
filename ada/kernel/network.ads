with Stone_Types; use Stone_Types;
package Network is
   procedure Initialize;
   function Get (Endpoint : U64; Path : String; Data : out Bytes) return Boolean;
end Network;
