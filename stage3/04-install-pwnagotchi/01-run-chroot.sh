#!/bin/bash -e

cd /opt
echo -e "\e[32m### Manually installing lgpio from source ###\e[0m"
wget http://abyz.me.uk/lg/lg.zip
unzip lg.zip
cd lg
make
make install

cd /opt
rm -r lg.zip lg/

# The source tree was copied in from this checkout by 00-run.sh, so the
# image contains exactly the code being built - not whatever happened to
# be on GitHub at build time.
cd /opt/pwnagotchi/
if [ -d /opt/.pwn ]; then
    rm -r /opt/.pwn
fi
if [ "$(uname -m)" = "armv6l" ]; then
    export QEMU_CPU=arm1176
fi

echo -e "\e[32m### Installing python virtual environment ###\e[0m"
python3 -m venv /opt/.pwn/ --system-site-packages
echo -e "\e[32m### Activating virtual environment ###\e[0m"
source /opt/.pwn/bin/activate

echo -e "\e[32m### Installing Pwnagotchi ###\e[0m"
export PATH="/root/.cargo/bin:$PATH"
source /root/.profile
source /root/.cargo/env
pip3 cache purge
pip3 install . --no-cache-dir
deactivate

ln -sf /opt/.pwn/bin/pwnagotchi /usr/bin/pwnagotchi
rm -r /opt/pwnagotchi
