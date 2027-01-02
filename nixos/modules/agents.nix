{ inputs, self, ... }:
{
  flake.nixosModules = {
    headless-agent = ../system/headless-agent.nix;
    virtual-spaces = ../system/virtual-spaces.nix;
    workstation = {
      imports = [
        ../system/agent-observability.nix
        self.nixosModules.headless-agent
        self.nixosModules.virtual-spaces
        ../system/t3code-protection.nix
      ];
      home-manager = {
        extraSpecialArgs.agentSkillSources.find-skills = inputs.skill-finder + "/skills/find-skills";
        users.joseph.imports = [
          ../home/ai-tools.nix
          ../home/codex.nix
          ../home/t3code.nix
        ];
      };
    };
  };
}
