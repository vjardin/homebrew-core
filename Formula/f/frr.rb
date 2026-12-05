class Frr < Formula
  include Language::Python::Shebang

  desc "FRRouting, IP routing protocol suite: BGP, OSPF, IS-IS, RIP, PIM, BFD and more"
  homepage "https://frrouting.org/"
  url "https://github.com/FRRouting/frr/archive/8dcfac5af23e82114ae63141dac1b8d0073e4715.tar.gz"
  version "10.9-pre20261205"
  sha256 "ce7491fe3595e0ff2b487e2a47e9b3e4592fcd67886fc6f00238d6d86a428d6e"
  license "GPL-2.0-or-later"
  head "https://github.com/FRRouting/frr.git", branch: "master"

  livecheck do
    url :head
    regex(/^frr[._-]v?(\d+(?:\.\d+)+)$/i)
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "bison" => :build # bison 2.3 of macOS is too old
  depends_on "libtool" => :build
  depends_on "pkgconf" => :build
  depends_on "c-ares"
  depends_on "json-c"
  depends_on "libssh"
  depends_on "libyang"
  depends_on "openssl@4"
  depends_on "python@3.15"
  depends_on "readline"
  depends_on "rtrlib"

  uses_from_macos "flex" => :build
  uses_from_macos "libxcrypt"
  uses_from_macos "net-snmp"

  on_linux do
    depends_on "elfutils"
  end

  allow_network_access! :test

  def install
    ENV.prepend_path "PATH", formula_opt_bin("bison")
    # the libyang bottle has no libyang.pc
    ENV["LIBYANG_CFLAGS"] = "-I#{formula_opt_include("libyang")}"
    ENV["LIBYANG_LIBS"] = "-L#{formula_opt_lib("libyang")} -lyang"
    if OS.mac?
      # the net-snmp-config of macOS prints the flags of its own build
      ENV["SNMP_CFLAGS"] = "-DNETSNMP_ENABLE_IPV6"
      ENV["SNMP_LIBS"] = "-lnetsnmpmibs -lnetsnmpagent -lnetsnmp"
      # workaround until FRRouting/frr#24689 is merged
      ENV.append "CPPFLAGS", "-DRONLY=NETSNMP_OLDAPI_RONLY -DRWRITE=NETSNMP_OLDAPI_RWRITE"
    end

    root_group = OS.mac? ? "wheel" : "root"
    args = %W[
      --sysconfdir=#{etc}
      --localstatedir=#{var}
      --runstatedir=#{var}/run
      --with-yangmodelsdir=#{pkgshare}/yang
      --enable-user=root
      --enable-group=#{root_group}
      --disable-capabilities
      --enable-sharpd
      --enable-snmp
      --enable-rpki
      --with-crypto=openssl
      --disable-doc
      PYTHON=#{formula_opt_bin("python@3.15")}/python3.15
    ]

    system "./bootstrap.sh"
    system "./configure", *args, *std_configure_args
    system "make"
    system "make", "install"

    rewrite_shebang detected_python_shebang(use_python_from_path: false), *sbin.glob("*.py")

    etc_files = %w[daemons frr.conf vtysh.conf support_bundle_commands.conf]
    (etc/"frr").install etc_files.map { |f| "tools/etc/frr/#{f}" }
  end

  post_install_steps do
    mkdir_p "run/frr", base: :var
    mkdir_p "log/frr", base: :var
    mkdir_p "lib/frr", base: :var
  end

  def caveats
    <<~EOS
      FRR runs as root. Enable daemons in #{etc}/frr/daemons, then:
        sudo #{opt_sbin}/frrinit.sh start
        sudo #{opt_sbin}/frrinit.sh stop
      and configure them with "sudo vtysh".
    EOS
  end

  test do
    port = free_port
    (testpath/"bgpd.conf").write <<~EOS
      router bgp 65001
       bgp router-id 192.0.2.1
       neighbor 192.0.2.2 remote-as 65002
      !
    EOS
    touch testpath/"vtysh.conf"
    with_test_process(sbin/"bgpd", "-n", "-S", "-l", "127.0.0.1", "-p", port.to_s, "-P", "0",
                      "--limit-fds", "1024", "--vty_socket", testpath, "-i", testpath/"bgpd.pid",
                      "-f", testpath/"bgpd.conf") do
      sleep 3
      output = shell_output("#{bin}/vtysh --vty_socket #{testpath} --config_dir #{testpath} " \
                            "-d bgpd -c 'show bgp summary'")
      assert_match "65001", output
    end
    assert_match "zebra version", shell_output("#{sbin}/zebra --version")
  end
end
