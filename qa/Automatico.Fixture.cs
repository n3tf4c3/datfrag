// Exercitado pelo roteiro do Windows Sandbox em um VHDX descartável de teste.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

class InstalacaoDeTeste {
    [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFile(string p, uint a, uint s, IntPtr sec, uint d, uint f, IntPtr template);
    [DllImport("kernel32", SetLastError=true)]
    static extern bool WriteFile(SafeFileHandle h, IntPtr data, uint count, out uint written, IntPtr overlap);
    [DllImport("kernel32", SetLastError=true)]
    static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint type, uint protection);
    [DllImport("kernel32", SetLastError=true)]
    static extern bool VirtualFree(IntPtr address, UIntPtr size, uint type);
    static string area, chave;
    static readonly byte[] pagina = new byte[4096];
    static void Gravar(string nome, byte valor) {
        for(int i=0;i<pagina.Length;i++) pagina[i]=valor;
        IntPtr ptr=VirtualAlloc(IntPtr.Zero, (UIntPtr)pagina.Length, 0x3000, 4);
        if(ptr==IntPtr.Zero) throw new Win32Exception();
        try {
            Marshal.Copy(pagina,0,ptr,pagina.Length);
            // Escrita direta e síncrona torna a autoria observável no próprio processo.
            using(var h=CreateFile(Path.Combine(area,nome),0x40000000,1,IntPtr.Zero,4,0xA0000080,IntPtr.Zero)) {
                if(h.IsInvalid) throw new Win32Exception();
                uint n; if(!WriteFile(h,ptr,(uint)pagina.Length,out n,IntPtr.Zero)||n!=pagina.Length) throw new Win32Exception();
            }
        } finally { VirtualFree(ptr,UIntPtr.Zero,0x8000); }
    }
    static void Alterar(string prefixo) {
        Gravar(prefixo+"-novo",71); Gravar(prefixo+"-alterado",72);
        File.Delete(Path.Combine(area,prefixo+"-apagado"));
        using(var k=Registry.LocalMachine.OpenSubKey(chave,true)) {
            k.SetValue(prefixo+"-novo", "criado", RegistryValueKind.String);
            k.SetValue(prefixo+"-alterado", 72, RegistryValueKind.DWord);
            k.DeleteValue(prefixo+"-apagado");
        }
    }
    static int Main(string[] args) {
        if(args.Length!=2 || !Regex.IsMatch(args[0],"^[0-9a-f]{32}$"))return 2;
        string id=args[0], papel=args[1];
        if(papel!="pai" && papel!="filho" && papel!="terceiro" && papel!="preparar")return 2;
        area=@"R:\estrato-qa-"+id; chave=@"Software\EstratoQa"+id;
        if(!File.Exists(Path.Combine(area,"criado-pelo-teste.txt")))return 2;
        if(papel=="preparar") {
            foreach(string prefixo in new [] {"pai","filho"}) {
                Gravar(prefixo+"-alterado",41); Gravar(prefixo+"-apagado",42);
            }
            foreach(string nome in new [] {"vizinho","misto","posterior"}) Gravar(nome,51);
            return 0;
        }
        using(var pronto=new EventWaitHandle(false,EventResetMode.ManualReset,"EstratoQaEscrita"+id))
        using(var feito=new EventWaitHandle(false,EventResetMode.ManualReset,"EstratoQaTermino"+id)) {
            if(papel=="terceiro") {
                if(!pronto.WaitOne(TimeSpan.FromMinutes(20)))return 3;
                Gravar("misto",99);
                using(var k=Registry.LocalMachine.OpenSubKey(chave,true)) k.SetValue("misto",99,RegistryValueKind.DWord);
                feito.Set();
                return 0;
            }
            if(papel=="filho") {
                Thread.Sleep(2200);
                Alterar("filho"); return 0;
            }
            Alterar("pai"); Gravar("misto",71); Gravar("posterior",73);
            using(var k=Registry.LocalMachine.OpenSubKey(chave,true)) {
                k.SetValue("misto",71,RegistryValueKind.DWord); k.SetValue("posterior",73,RegistryValueKind.DWord);
            }
            pronto.Set(); if(!feito.WaitOne(TimeSpan.FromSeconds(40)))return 4;
            using(var filho=Process.Start(new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName,id+" filho"){UseShellExecute=false})) {}
            return 0;
        }
    }
}
