#!/usr/bin/python3

import os
import stat
import socket
import subprocess
import sys
import getopt
import shutil
import platform
import time


def help():
    # Display Help
    print("Build and run backend and working environment. (Use 'yarn start' to run client -> https://github.com/ONLYOFFICE/DocSpace-client)")
    print()
    print("Syntax: available params [-h|f|s|e=|d|i")
    print("options:")
    print("h     Print this Help.")
    print("f     Force rebuild base images.")
    print("s     Run as SAAS otherwise as STANDALONE.")
    print("e     Run in mode (COMMUNITY (default), ENTERPRISE, DEVELOPER).")
    print("d     Run dnsmasq.")
    print("i     Run identity (oauth2).")
    print("n     Run without stop and build (re-run in different mode).")
    print()


def check_image(image_name):
    return image_name in subprocess.check_output(["docker", "images", "--format", "{{.Repository}}:{{.Tag}}"], text=True).split()


rd = os.path.dirname(os.path.abspath(__file__))
dir = os.path.abspath(os.path.join(rd, "..", ".."))
dockerDir = os.path.join(dir, "buildtools", "install", "docker")
devAppSettings = os.path.join(
    dir, "buildtools", "config", "appsettings.dev.json")
dnsmasqConf = os.path.join(dir, "buildtools", "config", "dnsmasq.conf")
# networks = socket.gethostbyname_ex(socket.gethostname())
local_ip = "host.docker.internal"  # networks[-1][-1]

# if local_ip == "127.0.0.1":
#     local_ip = networks[-1][0]

# if local_ip == "127.0.0.1":
#     print("Error: Local IP is 127.0.0.1", networks)
#     sys.exit(1)

doceditor = f"{local_ip}:5013"
sdk = f"{local_ip}:5099"
login = f"{local_ip}:5011"
client = f"{local_ip}:5001"
identity_auth = f"{local_ip}:8080"
identity_api = f"{local_ip}:9090"
management = f"{local_ip}:5015"
portal_url = f"http://{local_ip}"

force = False
dns = False
standalone = True
identity = False
skip_build = False
opensearch = False

migration_type = "STANDALONE"  # SAAS
# installation_type = "ENTERPRISE"
env_extension = ""
document_server_image_name = "onlyoffice/documentserver:latest"
base_domain = "localhost"
mysql_database = "onlyoffice_apps"
node_version = "dev"
node_image_name = "onlyoffice/4testing-apps-nodejs-runtime"
proxy_version = "dev"
proxy_image_name = "onlyoffice/4testing-apps-proxy-runtime"
# The tag names the .NET major of Dockerfile.runtime (DOTNET_RUN): the image is built only when the tag is missing
# (or with -f), so a new major needs a new tag, or an image of the old runtime is reused.
dotnet_version = "dev-11.0"
dotnet_image_name = "onlyoffice/4testing-apps-dotnet-runtime"
bin_dir = "bin/Debug"

# Get the options
argv = sys.argv[1:]

try:
    opts, args = getopt.getopt(argv, "hfse:din",
                               ["help",
                                "force",
                                "standalone",
                                "env=",
                                "dns",
                                "identity",
                                "nobuild"
                                ])
except:
    print("Error of parsing arguments")

for opt, arg in opts:
    if opt == "-h":
        help()
        sys.exit()
    elif opt == "-f":
        force = arg if arg else True
    elif opt == "-s":
        standalone = arg if arg else False
    elif opt == "-e":
        env_extension = arg if arg else ""
    elif opt == "-d":
        dns = arg if arg else True
    elif opt == "-i":
        identity = arg if arg else True
    elif opt == "-n":
        skip_build = arg if arg else True
    elif opt == "-o":
        opensearch = arg if arg else True
    else:
        print("Error: Invalid '-" + opt + "' option")
        sys.exit()

start = time.time()

print("Run script directory:", dir)
print("Root directory:", dir)
print("Docker files root directory:", dockerDir)

print()
print(f"SERVICE_DOCEDITOR: {doceditor}")
print(f"SERVICE_SDK: {sdk}")
print(f"SERVICE_LOGIN: {login}")
print(f"SERVICE_CLIENT: {client}")
print(f"SERVICE_MANAGEMENT: {management}")

if identity == True:
    print(f"SERVICE_IDENTITY: {identity_auth}")
    print(f"SERVICE_IDENTITY_API: {identity_api}")

if opensearch == True:
    print(f"SERVICE_OPENSEARCH: {opensearch}")

# print(f"APPS_APP_URL: {portal_url}")

print()
print("FORCE REBUILD BASE IMAGES:", force)
print("Run dnsmasq:", dns)
print("Run identity:", identity)
print("Run opensearch:", opensearch)
print("Skip stop and build:", skip_build)

if standalone == False:
    migration_type = "SAAS"
    base_domain = "apps.site"
    mysql_database = "onlyoffice_apps"  # "onlyoffice_apps_saas"

if env_extension == "enterprise":
    # installation_type = "ENTERPRISE"
    document_server_image_name = "onlyoffice/documentserver-ee:latest"
    mysql_database = "onlyoffice_apps"  # "onlyoffice_apps_enterprise"
elif env_extension == "developer":
    # installation_type = "DEVELOPER"
    document_server_image_name = "onlyoffice/documentserver-de:latest"
    mysql_database = "onlyoffice_apps"  # "onlyoffice_apps_developer"
else:
    env_extension = ""
    # installation_type = "COMMUNITY"
    document_server_image_name = "onlyoffice/documentserver:latest"
    mysql_database = "onlyoffice_apps"  # "onlyoffice_apps_community"

print()
print("MIGRATION TYPE:", migration_type)
# print("INSTALLATION TYPE:", installation_type)
print("ENV_EXTENSION:", env_extension)
print("BASE DOMAIN:", base_domain)
print("MYSQL DATABASE:", mysql_database)
print("DS image:", document_server_image_name)

print()

if skip_build == False:
    # Stop all backend services
    subprocess.run(["python", os.path.join(
        dir, "buildtools", "start", "stop.backend.docker.py")])

print("Run MySQL")

arch_name = platform.uname().machine

print(f"PLATFORM {arch_name}")

existsnetwork = subprocess.check_output(
    ["docker", "network", "ls"]).decode("utf-8").splitlines()
existsnetwork = [line.split()[1] for line in existsnetwork]

if "onlyoffice" not in existsnetwork:
    subprocess.run(["docker", "network", "create",
                   "--driver", "bridge", "onlyoffice"])

if arch_name == "x86_64" or arch_name == "AMD64":
    print("CPU Type: x86_64 -> run db.yml")
    os.environ["MYSQL_DATABASE"] = mysql_database
    subprocess.run(["docker", "compose",
                    "-f", os.path.join(dockerDir, "db.yml"),
                    "-f", os.path.join(dockerDir, "build", "dev", "db.dev.yml"), "up", "-d"])
elif arch_name == "arm64":
    print("CPU Type: arm64 -> run db.yml with arm64v8 image")
    os.environ["MYSQL_IMAGE"] = "arm64v8/mysql:8.3.0-oracle"
    os.environ["MYSQL_DATABASE"] = mysql_database
    subprocess.run(["docker", "compose",
                    "-f", os.path.join(dockerDir, "db.yml"),
                    "-f", os.path.join(dockerDir, "build", "dev", "db.dev.yml"), "up", "-d"])
else:
    print("Error: Unknown CPU Type:", arch_name)
    sys.exit(1)

if dns == True:
    print("Run local dns server")
    os.environ["ROOT_DIR"] = dir
    subprocess.run(["docker", "compose", "--env-file", os.path.join(dockerDir, ".env"), "-f",
                   os.path.join(dockerDir, "build", "dev", "dnsmasq.yml"), "up", "-d"])

if skip_build == False:
    # print("Clear publish folder")
    # shutil.rmtree(os.path.join(dir, "publish/services"), True)

    # print("Build backend services (to 'publish/' folder)")
    # subprocess.run(["python", os.path.join(dir, "buildtools", "install", "common", "build-services.py")])
    print("== Build ASC.Web.slnx ==")
    subprocess.run(["dotnet", "build", os.path.join(
        dir, "server", "ASC.Web.slnx")])

    print("== Build ASC.Migrations.slnx ==")
    subprocess.run(["dotnet", "build", os.path.join(
        dir, "server", "ASC.Migrations.slnx")])

    DOCKER_ENTRYPOINT = "docker-entrypoint.py"
    DOCKER_ENTRYPOINT_PATH = os.path.join(
        dir, "buildtools", "install", "docker", "build", "entrypoints", DOCKER_ENTRYPOINT)

    BACKEND_NODEJS_SERVICES = ["ASC.SsoAuth", "ASC.AI.Chat"]
    for service in BACKEND_NODEJS_SERVICES:
        # print(f"== Build {service} project ==")
        src = os.path.join(dir, "server", "common", service)
        subprocess.run(["yarn", "install"], cwd=src, shell=(os.name == "nt"))
        print(f"== Add docker-entrypoint.py to {service}")
        shutil.copyfile(DOCKER_ENTRYPOINT_PATH,
                        os.path.join(src, DOCKER_ENTRYPOINT))

    BACKEND_DOTNETCORE_SERVICES = [
        "web/ASC.Web.Api",
        "web/ASC.Web.Studio",
        "web/ASC.Web.HealthChecks.UI",
        "products/ASC.Files/Server",
        "products/ASC.Files/Worker",
        "products/ASC.People/Server",
        "products/ASC.AI/Server",
        "products/ASC.AI/Worker",
        "common/services/ASC.Data.Backup",
        "common/services/ASC.Notify",
        "common/services/ASC.Studio.Notify",
        "common/services/ASC.Data.Backup.Worker",
        "common/services/ASC.ClearEvents",
        "common/services/ASC.ApiSystem",
        "common/services/ASC.TelegramService",
        "common/services/ASC.Identity",
    ]

    for service in BACKEND_DOTNETCORE_SERVICES:
        print(f"== Add {DOCKER_ENTRYPOINT} to {service}")
        dst = os.path.join(dir, "server", service, bin_dir)
        shutil.copyfile(DOCKER_ENTRYPOINT_PATH,
                        os.path.join(dst, DOCKER_ENTRYPOINT))

    WINDOWS_LINE_ENDING = b'\r\n'
    UNIX_LINE_ENDING = b'\n'

    # The entrypoint sources the shared helpers from its own directory
    for entrypoint_file in ("docker-migration-entrypoint.sh", "entrypoint-functions.sh"):
        print(f"== Add {entrypoint_file} to ASC.Migration.Runner ==")
        file_path = os.path.join(dir, "server", "common", "Tools", "ASC.Migration.Runner",
                                 bin_dir, entrypoint_file)
        src_file_path = os.path.join(
            dir, "buildtools", "install", "docker", "build", "entrypoints", entrypoint_file)

        with open(src_file_path, 'rb') as open_file:
            content = open_file.read()

        content = content.replace(WINDOWS_LINE_ENDING, UNIX_LINE_ENDING)

        with open(file_path, 'wb') as open_file:
            open_file.write(content)

        st = os.stat(file_path)
        os.chmod(file_path, st.st_mode | stat.S_IEXEC)

# sys.exit()

dotnet_image = f"{dotnet_image_name}:{dotnet_version}"
exists = check_image(dotnet_image)

if not exists or force == True:
    print("Build dotnet base image from source (apply new dotnet config)")
    subprocess.run(["docker", "build", "-t", dotnet_image, "-f",
                   os.path.join(dockerDir, "build", "Dockerfile.runtime"), "--target", "dotnetrun", "."])
else:
    print(f"SKIP build {dotnet_image} (already exists)")


node_image = f"{node_image_name}:{node_version}"
exists = check_image(node_image)

if not exists or force == True:
    print("Build nodejs base image from source")
    subprocess.run(["docker", "build", "-t", node_image, "-f",
                   os.path.join(dockerDir, "build", "Dockerfile.runtime"), "--target", "noderun", "."])
else:
    print(f"SKIP build {node_image} (already exists)")

proxy_image = f"{proxy_image_name}:{proxy_version}"
exists = check_image(proxy_image)

if not exists or force == True:
    print("Build proxy base image from source (apply new nginx config)")
    subprocess.run(["docker", "build", "-t", proxy_image, "-f",
                   os.path.join(dockerDir, "build", "Dockerfile.runtime"), "--target", "router", "."])
else:
    print(f"SKIP build {proxy_image} (already exists)")

print("Run migration and services")

os.environ["ENV_EXTENSION"] = env_extension
os.environ["APP_CORE_BASE_DOMAIN"] = base_domain
# os.environ["INSTALLATION_TYPE"] = installation_type
os.environ["Baseimage_Dotnet_Run"] = "onlyoffice/4testing-apps-dotnet-runtime:" + dotnet_version
os.environ["Baseimage_Nodejs_Run"] = "onlyoffice/4testing-apps-nodejs-runtime:" + node_version
os.environ["Baseimage_Proxy_Run"] = "onlyoffice/4testing-apps-proxy-runtime:" + proxy_version
os.environ["DOCUMENT_SERVER_IMAGE_NAME"] = document_server_image_name
os.environ["SERVICE_DOCEDITOR"] = doceditor
os.environ["SERVICE_SDK"] = sdk
os.environ["SERVICE_LOGIN"] = login
os.environ["SERVICE_MANAGEMENT"] = management
os.environ["SERVICE_CLIENT"] = client
os.environ["SERVICE_IDENTITY"] = identity_auth
os.environ["SERVICE_IDENTITY_API"] = identity_api
os.environ["ROOT_DIR"] = dir
os.environ["BUILD_PATH"] = "/var/www"
os.environ["SRC_PATH"] = os.path.join(dir, "publish/services")
os.environ["DATA_DIR"] = os.path.join(dir, "data")
os.environ["APP_URL_PORTAL"] = portal_url
os.environ["MIGRATION_TYPE"] = migration_type
os.environ["MYSQL_DATABASE"] = mysql_database
os.environ["BIN_DIR"] = bin_dir
subprocess.run(["docker", "compose", "--env-file", os.path.join(dockerDir, ".env"), "-f", os.path.join(dockerDir, "build", "dev", "apps.profiles.yml"), "-f", os.path.join(
    dockerDir, "build", "dev", "apps.overcome.yml"), "--profile", "migration-runner", "--profile", "backend-local", "up", "-d"])

if identity:
    print("Run identity")
    # The second Identity container of earlier versions holds port 8080
    subprocess.run(["docker", "rm", "-f", "onlyoffice-identity-authorization"])
    subprocess.run(["docker", "compose", "--env-file", os.path.join(dockerDir, ".env"), "-f",
                   os.path.join(dockerDir, "build", "dev", "identity.dev.yml"), "up", "-d"])

if opensearch:
    print("Run opensearch")
    subprocess.run(["docker-compose", "-f",
                   os.path.join(dockerDir, "opensearch.yml"), "up", "-d"])

print()
print("Run script directory:", dir)
print("Root directory:", dir)
print("Docker files root directory:", dockerDir)

print()
print(f"SERVICE_DOCEDITOR: {doceditor}")
print(f"SERVICE_SDK: {sdk}")
print(f"SERVICE_LOGIN: {login}")
print(f"SERVICE_CLIENT: {client}")
print(f"SERVICE_MANAGEMENT: {management}")

if identity == True:
    print(f"SERVICE_IDENTITY: {identity_auth}")
    print(f"SERVICE_IDENTITY_API: {identity_api}")

print()
print("FORCE REBUILD BASE IMAGES:", force)
print("DNSMASQ ENABLED:", dns)

print()
print("MIGRATION TYPE:", migration_type)
# print("INSTALLATION TYPE:", installation_type)
print("ENV_EXTENSION:", env_extension)
print("BASE DOMAIN:", base_domain)
print("MYSQL DATABASE:", mysql_database)
print("DS image:", document_server_image_name)
print()

if dns == True and standalone == False:
    print(f"APPS_URL: http://localhost.apps.site")
    print()
    print("!!!DO NOT FORGET TO CONFIGURE DNSMASQ!!!")
    print()
    print("1. Enable DNSMASQ as a local DNS server")
    print(f"2. Edit configuration: {dnsmasqConf}")
    print("3. Replace: server=/site/[your_local_ipv4]")
    print("4. Replace: address=/apps.site/[your_local_ipv4]")
    print("5. Restart dnsmasq service")
    print("6. Run in terminal: ping apps.site")
else:
    hostname = socket.gethostname()
    print(f"APPS_URL: http://{hostname} or http://[your_local_ipv4]")

end = time.time()

delta = end - start

print()
print(f"Time Elapsed {time.strftime(
    '%H:%M:%S', time.gmtime(delta))}")
print()
