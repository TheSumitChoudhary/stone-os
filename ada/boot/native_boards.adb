with Boot_Trees; use Boot_Trees;
package body Native_Boards is
   function Identify (Data : Blob) return Board_Kind is
      type Node is (Root, Chosen, SoC, Wrapper, UART, Alor_PSCI, Virt_PSCI, PL011, Virtio);
      function Get (Path : Node; Name : String) return Property_View is
      begin
         case Path is
            when Alor_PSCI =>
               return Property (Data, "/soc/psci", Name);
            when Virt_PSCI =>
               return Property (Data, "/psci", Name);
            when PL011 =>
               return Property (Data, "/pl011@9000000", Name);
            when Virtio =>
               return Property (Data, "/virtio_mmio@a000000", Name);
            when Root =>
               return Property (Data, "/", Name);
            when Chosen =>
               return Property (Data, "/chosen", Name);
            when SoC =>
               return Property (Data, "/soc", Name);
            when Wrapper =>
               return Property (Data, "/soc/qcom,qupv3_1_geni_se@ac0000", Name);
            when UART =>
               return Property
                   (Data,
                    "/soc/qcom,qupv3_1_geni_se@ac0000/qcom,qup_uart@a9c000",
                    Name);
         end case;
      end Get;
      function Bytes_Are (Path : Node; Name : String; Value : Blob) return Boolean is
         V : constant Property_View := Get (Path, Name);
      begin
         return V.Found
           and then not V.Ambiguous
           and then V.Length = Value'Length
           and then (V.Length = 0 or else Data (V.Offset .. V.Offset + V.Length - 1) = Value);
      end Bytes_Are;
      function Text_Is (Path : Node; Name, Value : String) return Boolean is
         V : constant Property_View := Get (Path, Name);
      begin
         if not V.Found or else V.Ambiguous or else V.Length /= Value'Length + 1 then
            return False;
         end if;
         for I in Value'Range loop
            if Natural (Data (V.Offset + (I - Value'First))) /= Character'Pos (Value (I)) then
               return False;
            end if;
         end loop;
         return Natural (Data (V.Offset + V.Length - 1)) = 0;
      end Text_Is;
      function Enabled (Path : Node) return Boolean is
         S : constant Property_View := Get (Path, "status");
      begin
         return not S.Ambiguous
           and then
           (not S.Found
            or else Text_Is (Path, "status", "ok")
            or else Text_Is (Path, "status", "okay"));
      end Enabled;
      function Cells (Path : Node; Count : Byte) return Boolean is
         Value : constant Blob := (0, 0, 0, Count);
      begin
         return Bytes_Are (Path, "#address-cells", Value)
           and then Bytes_Are (Path, "#size-cells", Value);
      end Cells;
   begin
      case Inspect (Data) is
         when QEMU_Virt =>
            if Cells (Root, 2)
              and then Enabled (Root)
              and then Enabled (PL011)
              and then Enabled (Virtio)
              and then Text_Is (Chosen, "stdout-path", "/pl011@9000000")
              and then Text_Is (PL011, "compatible", "arm,pl011" & ASCII.NUL & "arm,primecell")
              and then Bytes_Are (PL011, "reg", (0, 0, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16, 0))
              and then Text_Is (Virtio, "compatible", "virtio,mmio")
              and then Bytes_Are (Virtio, "reg", (0, 0, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0))
              and then Enabled (Virt_PSCI)
            then
               if Text_Is (Virt_PSCI, "method", "hvc") then
                  return Virt;
               elsif Text_Is (Virt_PSCI, "method", "smc") then
                  return Virt_SMC;
               end if;
            end if;
         when Qualcomm_Alor =>
            if Text_Is
                (Chosen,
                 "stdout-path",
                 "/soc/qcom,qupv3_1_geni_se@ac0000/qcom,qup_uart@a9c000:115200n8")
              and then Enabled (Root)
              and then Enabled (SoC)
              and then Enabled (Wrapper)
              and then Enabled (UART)
              and then Cells (Root, 2)
              and then Cells (SoC, 2)
              and then Text_Is (SoC, "compatible", "simple-bus")
              and then Bytes_Are (SoC, "ranges", (0 .. 18 => 0, 19 => 16, 20 .. 23 => 0))
              and then Text_Is (Wrapper, "compatible", "qcom,geni-se-qup")
              and then Cells (Wrapper, 1)
              and then Bytes_Are (Wrapper, "ranges", (1 .. 0 => 0))
              and then Text_Is (UART, "compatible", "qcom,geni-debug-uart")
              and then Bytes_Are (UART, "reg", (0, 16#A9#, 16#C0#, 0, 0, 0, 16#40#, 0))
            then
               if Enabled (Alor_PSCI)
                 and then Text_Is (Alor_PSCI, "compatible", "arm,psci-1.0")
                 and then Text_Is (Alor_PSCI, "method", "smc")
               then
                  return Alor_UART_SMC;
               end if;
               return Alor_UART;
            end if;
         when others =>
            null;
      end case;
      return Unsupported;
   end Identify;
end Native_Boards;
